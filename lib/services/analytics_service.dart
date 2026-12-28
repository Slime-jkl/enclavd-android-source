import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/web_http_stub.dart'
    if (dart.library.html) '../api/web_http_html.dart';

/// Offline-first, batching analytics for the Android app.
///
/// Events are appended to an in-memory queue that is mirrored to a small JSON
/// file in app-private storage. A single periodic timer uploads whole batches
/// to `api/v1/app_events` (one request in flight, exponential backoff after
/// failures, a little random jitter so all phones do not sync at once). The
/// queue is also flushed when the app goes to the background.
///
/// Why HTTP batches and not a WebSocket: analytics is delay-tolerant, so a
/// persistent socket would cost battery and a server connection per user while
/// buying nothing. Batching keeps request volume low enough that the ingest
/// endpoint never sees one write per event.
///
/// Every failure is swallowed: analytics must never break the UI, slow down a
/// tap, or change what the user sees. Reads/writes are best-effort and the
/// queue is capped so a long offline period cannot grow without bound.
class AnalyticsService with WidgetsBindingObserver {
  AnalyticsService({
    required this.endpoint,
    required this.domain,
    required this.userAgent,
    required this.appVersion,
    this.flavor = '',
    this.platform = '',
    this.flushInterval = const Duration(seconds: 60),
    this.maxBatch = 50,
    this.maxQueue = 2000,
    this.requestTimeout = const Duration(seconds: 10),
    this.observeLifecycle = true,
    Future<Directory> Function()? supportDirectory,
    File? queueFile,
  })  : _supportDirectory = supportDirectory,
        _queueFileOverride = queueFile;

  /// App-wide instance set by AppServices.create; null when analytics is off
  /// (debug/dev builds, or when the user opts out), so callers use the
  /// null-safe `AnalyticsService.instance?.pageview('/path')`.
  static AnalyticsService? instance;

  static const String enabledPrefsKey = 'analytics_enabled';
  static const String _anonIdPrefsKey = 'analytics_anonymous_id';

  /// No screen interaction for this long starts a new session.
  static const Duration sessionTimeout = Duration(minutes: 30);

  /// Same screen reported twice in this window is treated as a duplicate.
  static const Duration screenDebounce = Duration(seconds: 2);

  /// A single screen dwell is capped so an idle/untracked screen cannot
  /// report a multi-hour "view".
  static const Duration maxDwell = Duration(minutes: 30);

  static const int maxProps = 16;
  static const int maxPropValueChars = 512;
  static const int _maxBatchesPerFlush = 4;
  static const Duration _maxBackoff = Duration(minutes: 15);
  static const Duration _persistDelay = Duration(seconds: 2);

  final String endpoint;
  final String domain;
  final String userAgent;
  final String appVersion;
  final String flavor;

  /// Explicit platform name (android, ios, windows, linux, macos, web).
  /// Falls back to dart:io's operating system when not supplied.
  final String platform;
  final Duration flushInterval;
  final int maxBatch;
  final int maxQueue;
  final Duration requestTimeout;
  final bool observeLifecycle;

  final Future<Directory> Function()? _supportDirectory;
  final File? _queueFileOverride;

  final List<Map<String, dynamic>> _queue = [];
  final Random _random = Random();
  final Map<String, dynamic> _deviceInfo = {};
  static const MethodChannel _deviceChannel =
      MethodChannel('enclavd/device_info');

  File? _queueFile;
  String? _anonymousId = _newId();
  int? _userId;
  String? _sessionId;
  DateTime? _sessionLastActivityAt;
  String? _currentScreen;
  DateTime? _screenStartedAt;
  String? _lastScreenPath;
  DateTime _lastScreenAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _foregroundStartedAt;
  DateTime? _retryAfter;
  bool _enabled = true;
  bool _started = false;
  bool _inForeground = false;
  bool _flushing = false;
  bool _autoSchedule = false;
  bool _disposed = false;
  int _failures = 0;
  Timer? _timer;
  Timer? _persistTimer;

  /// True when the user has not opted out. A disabled service queues nothing
  /// and sends nothing.
  bool get isEnabled => _enabled;

  /// Loads persisted settings/queue and starts the sync timer. Safe to call
  /// more than once; the first call wins.
  Future<void> start({bool schedule = true}) async {
    if (_started || _disposed) return;
    _started = true;
    _autoSchedule = schedule;
    try {
      final prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool(enabledPrefsKey) ?? true;
      _anonymousId = prefs.getString(_anonIdPrefsKey);
      if (_anonymousId == null || _anonymousId!.length < 16) {
        _anonymousId = _newId();
        unawaited(prefs.setString(_anonIdPrefsKey, _anonymousId!));
      }
      if (!_enabled) _queue.clear();
    } catch (_) {
      _anonymousId ??= _newId();
    }
    try {
      if (_queueFileOverride != null) {
        _queueFile = _queueFileOverride;
      } else if (kIsWeb) {
        // The browser has no app-private file storage; the queue stays in
        // memory for this tab (shared_preferences still persists settings).
        _queueFile = null;
      } else {
        _queueFile = await _resolveQueueFile();
      }
      if (_enabled) await _loadQueue();
    } catch (_) {
      _queueFile = _queueFileOverride;
    }
    await _loadDeviceInfo();
    if (observeLifecycle) {
      WidgetsBinding.instance.addObserver(this);
      if (_enabled) _onForeground();
    }
    if (_enabled) _armNext();
  }

  /// Associates new events with a signed-in account. The server hashes this
  /// id before it reaches monitoring storage; the app never sends a username
  /// or email.
  void identify(int? userId) {
    _userId = userId;
  }

  /// Turns collection on/off. Opting out clears anything still waiting to be
  /// uploaded so nothing is sent later by surprise.
  Future<void> setEnabled(bool enabled) async {
    if (_enabled == enabled) return;
    _enabled = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(enabledPrefsKey, enabled);
    } catch (_) {
      // Best-effort preference write.
    }
    if (!enabled) {
      _timer?.cancel();
      _timer = null;
      _persistTimer?.cancel();
      _persistTimer = null;
      _queue.clear();
      await _deleteQueueFile();
    } else if (_started) {
      _onForeground();
      _armNext();
    }
  }

  /// Records a screen view for a site-style path (e.g. '/feed', '/profile').
  /// Called both from the route observer and from screens' initState; the
  /// debounce/dedupe keeps those two sources from double-counting.
  void pageview(String path) {
    if (!_enabled || _disposed) return;
    final normalized = path.startsWith('/') ? path : '/$path';
    final now = DateTime.now();
    if (normalized == _lastScreenPath &&
        now.difference(_lastScreenAt) < screenDebounce) {
      return;
    }
    // Already on this screen: keep accumulating dwell, don't start a new view.
    if (normalized == _currentScreen) return;

    _closeScreen(now);
    _lastScreenPath = normalized;
    _lastScreenAt = now;
    _currentScreen = normalized;
    _screenStartedAt = now;
    _enqueue('pageview', now, urlPath: normalized);
  }

  /// Records a custom event, e.g. event('post_liked', props: {'post_id': 42}).
  /// Names must be short identifiers; props are trimmed/scalar-only and the
  /// caller must never pass message bodies, search text, emails or tokens.
  void event(String name, {Map<String, dynamic>? props}) {
    if (!_enabled || _disposed) return;
    if (!_validName.hasMatch(name)) return;
    _enqueue(name, DateTime.now(), props: props);
  }

  /// Alias used by newer call sites.
  void trackEvent(String name, {Map<String, dynamic>? props}) =>
      event(name, props: props);

  /// Reports an in-app error. The message and stack are queued like any other
  /// event and capped in size.
  void error(String message, {String? stack, String? screen}) {
    if (!_enabled || _disposed) return;
    event('app_error', props: {
      'message': _clip(message, maxPropValueChars),
      if (stack != null && stack.isNotEmpty)
        'stack': _clip(stack, maxPropValueChars),
      if (screen != null) 'screen': screen,
    });
  }

  /// Uploads queued events now. Safe to call from anywhere; never throws.
  /// [force] bypasses the failure backoff (used when leaving the app).
  Future<void> flush({bool force = false}) async {
    if (!_enabled || _disposed || _flushing || _queue.isEmpty) return;
    final now = DateTime.now();
    if (!force && _retryAfter != null && now.isBefore(_retryAfter!)) return;
    _flushing = true;
    try {
      var batches = 0;
      while (_enabled && _queue.isNotEmpty && batches < _maxBatchesPerFlush) {
        final batch = List<Map<String, dynamic>>.from(_queue.take(maxBatch));
        final ok = await _sendBatch(batch);
        if (!ok) {
          _failures = min(_failures + 1, 8);
          final seconds = min(
            flushInterval.inSeconds * (1 << _failures),
            _maxBackoff.inSeconds,
          );
          _retryAfter = DateTime.now()
              .add(Duration(seconds: max(flushInterval.inSeconds, seconds)));
          break;
        }
        if (_enabled && _queue.length >= batch.length) {
          _queue.removeRange(0, batch.length);
        }
        batches++;
        _failures = 0;
        _retryAfter = null;
      }
    } finally {
      _flushing = false;
      await _persistNow();
    }
    if (_enabled && _autoSchedule) _armNext();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _onForeground();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _onBackground();
    }
  }

  void _onForeground() {
    if (!_enabled || _disposed || _inForeground) return;
    final now = DateTime.now();
    _inForeground = true;
    _foregroundStartedAt = now;
    final expired = _sessionId == null ||
        _sessionLastActivityAt == null ||
        now.difference(_sessionLastActivityAt!) > sessionTimeout;
    if (expired) _sessionId = _newId();
    _sessionLastActivityAt = now;
    _enqueue('app_open', now, props: {'new_session': expired}, touch: false);
    if (_currentScreen != null && _screenStartedAt == null) {
      _screenStartedAt = now;
    }
  }

  void _onBackground() {
    if (!_enabled || _disposed || !_inForeground) return;
    final now = DateTime.now();
    final started = _foregroundStartedAt;
    _closeScreen(now);
    if (started != null) {
      final ms = now.difference(started).inMilliseconds;
      _enqueue(
        'app_background',
        now,
        props: {'foreground_ms': max(0, ms)},
        touch: false,
      );
    }
    _inForeground = false;
    _foregroundStartedAt = null;
    _sessionLastActivityAt = now;
    unawaited(_flushAndPersist());
  }

  Future<void> _flushAndPersist() async {
    await flush(force: true);
    await _persistNow();
  }

  void _closeScreen(DateTime now) {
    final screen = _currentScreen;
    final started = _screenStartedAt;
    if (screen == null || started == null) return;
    var dwell = now.difference(started).inMilliseconds;
    if (dwell < 0) dwell = 0;
    dwell = min(dwell, maxDwell.inMilliseconds);
    _enqueue(
      'screen_exit',
      now,
      props: {'screen': screen, 'dwell_ms': dwell},
      urlPath: screen,
      touch: false,
    );
    _screenStartedAt = null;
  }

  void _enqueue(
    String name,
    DateTime now, {
    Map<String, dynamic>? props,
    String? urlPath,
    bool touch = true,
  }) {
    if (!_enabled || _disposed) return;
    if (touch) _touchSession(now);
    final event = _buildEvent(name, now, props, urlPath);
    _queue.add(event);
    if (_queue.length > maxQueue) {
      _queue.removeRange(0, _queue.length - maxQueue);
    }
    _schedulePersist();
  }

  void _touchSession(DateTime now) {
    final last = _sessionLastActivityAt;
    if (_sessionId == null ||
        last == null ||
        now.difference(last) > sessionTimeout) {
      _sessionId = _newId();
    }
    _sessionLastActivityAt = now;
  }

  Future<void> _loadDeviceInfo() async {
    // Screen/viewport info from the Flutter view. Logical pixels (physical /
    // devicePixelRatio), matching the server-side 1..10000 smallint range.
    try {
      final views = WidgetsBinding.instance.platformDispatcher.views;
      if (views.isNotEmpty) {
        final view = views.first;
        final dpr = view.devicePixelRatio;
        if (dpr > 0) {
          final width = (view.physicalSize.width / dpr).round();
          final height = (view.physicalSize.height / dpr).round();
          if (width > 0 && width <= 10000) _deviceInfo['sw'] = width;
          if (height > 0 && height <= 10000) _deviceInfo['sh'] = height;
          final rounded = (dpr * 100).round() / 100;
          if (rounded >= 0.1 && rounded <= 10.0) _deviceInfo['dpr'] = rounded;
        }
      }
    } catch (_) {
      // No view/binding yet; screen size simply stays absent.
    }
    try {
      final tz = DateTime.now().timeZoneName;
      if (tz.isNotEmpty) _deviceInfo['tz'] = _clip(tz, 64);
    } catch (_) {}
    try {
      if (!kIsWeb && Platform.isAndroid) {
        final info = await _deviceChannel
            .invokeMapMethod<String, dynamic>('getDeviceInfo')
            .timeout(const Duration(milliseconds: 800));
        if (info != null) {
          final model = info['model'];
          if (model is String && model.isNotEmpty) {
            _deviceInfo['dm'] = _clip(model, 128);
          }
          final osVersion = info['osVersion'];
          if (osVersion is String && osVersion.isNotEmpty) {
            _deviceInfo['osv'] = _clip(osVersion, 128);
          }
          final deviceClass = info['deviceClass'];
          if (deviceClass is String && deviceClass.isNotEmpty) {
            _deviceInfo['dc'] = _clip(deviceClass, 16);
          }
        }
      }
    } catch (_) {
      // Platform channel unavailable (tests/other shells) — continue with
      // whatever can be derived from dart:io/Flutter, never break startup.
    }
    if (!_deviceInfo.containsKey('osv')) {
      try {
        if (!kIsWeb) {
          final version = Platform.operatingSystemVersion;
          if (version.isNotEmpty) _deviceInfo['osv'] = _clip(version, 128);
        }
      } catch (_) {}
    }
    if (!_deviceInfo.containsKey('dc')) {
      final width = _deviceInfo['sw'] as int?;
      final height = _deviceInfo['sh'] as int?;
      if (width != null && height != null) {
        final shortest = min(width, height);
        if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
          _deviceInfo['dc'] = shortest >= 600 ? 'tablet' : 'phone';
        } else if (!kIsWeb) {
          _deviceInfo['dc'] = 'desktop';
        }
      }
    }
  }

  Map<String, dynamic> _buildEvent(
    String name,
    DateTime now,
    Map<String, dynamic>? props,
    String? urlPath,
  ) {
    final path = urlPath ?? _currentScreen ?? '/';
    String platformName = platform;
    if (platformName.isEmpty) {
      try {
        platformName = kIsWeb ? 'web' : Platform.operatingSystem;
      } catch (_) {
        platformName = '';
      }
    }
    final event = <String, dynamic>{
      'n': name,
      'ts': now.millisecondsSinceEpoch,
      'sid': _sessionId,
      'aid': _anonymousId,
      'v': appVersion,
      'fl': flavor,
      // On the web dart:io's Platform is unavailable; report the resolved
      // platform name ('web' when the build did not pin one explicitly).
      'os': platformName,
      'u': 'https://$domain$path',
      'd': domain,
      ..._deviceInfo,
    };
    if (platformName.isNotEmpty) event['pl'] = platformName;
    if (_userId != null) event['uid'] = _userId;
    final clean = _sanitizeProps(props);
    if (clean.isNotEmpty) event['p'] = clean;
    return event;
  }

  Map<String, dynamic> _sanitizeProps(Map<String, dynamic>? props) {
    final clean = <String, dynamic>{};
    final source = <String, dynamic>{
      if (_currentScreen != null &&
          (props == null || !props.containsKey('screen')))
        'screen': _currentScreen,
      if (props != null) ...props,
    };
    for (final entry in source.entries) {
      if (clean.length >= maxProps) break;
      final key = entry.key;
      if (key.isEmpty || key.length > 64) continue;
      final value = entry.value;
      if (value is bool || value is num || value == null) {
        clean[key] = value;
      } else if (value is String) {
        clean[key] = _clip(value, maxPropValueChars);
      }
      // Lists/maps are deliberately dropped: analytics props are flat scalars.
    }
    return clean;
  }

  Future<bool> _sendBatch(List<Map<String, dynamic>> batch) async {
    final payload = jsonEncode({'events': batch});
    if (kIsWeb) {
      try {
        final reply = await webHttpRequest(
          method: 'POST',
          url: Uri.base.resolve(endpoint),
          headers: <String, String>{
            'Content-Type': 'application/json; charset=utf-8',
            'User-Agent': userAgent,
          },
          body: payload,
          timeout: requestTimeout,
        );
        final status = reply.status;
        if (status >= 200 && status < 300) return true;
        // Same policy as native: retry throttling/transient failures, drop
        // a batch the server permanently rejects.
        return status != 408 && status != 429 && status < 500;
      } catch (_) {
        return false;
      }
    }
    HttpClient? client;
    try {
      client = HttpClient();
      final request =
          await client.postUrl(Uri.parse(endpoint)).timeout(requestTimeout);
      request.headers.contentType =
          ContentType('application', 'json', charset: 'utf-8');
      request.headers.set(HttpHeaders.userAgentHeader, userAgent);
      final body = utf8.encode(payload);
      request.contentLength = body.length;
      request.add(body);
      final response = await request.close().timeout(requestTimeout);
      await response.drain<void>().timeout(requestTimeout);
      final status = response.statusCode;
      if (status >= 200 && status < 300) return true;
      // Retry later on throttling/transient server problems; drop a batch the
      // server permanently rejects so one bad event cannot wedge the queue.
      return status != HttpStatus.requestTimeout &&
          status != HttpStatus.tooManyRequests &&
          status < 500;
    } catch (_) {
      return false;
    } finally {
      client?.close(force: true);
    }
  }

  void _armNext() {
    if (!_enabled || _disposed || !_autoSchedule) return;
    _timer?.cancel();
    Duration delay;
    final retryAfter = _retryAfter;
    if (retryAfter != null) {
      final remaining = retryAfter.difference(DateTime.now());
      delay = remaining.isNegative ? Duration.zero : remaining;
    } else {
      final jitterMs =
          (flushInterval.inMilliseconds * 0.2 * _random.nextDouble()).round();
      delay = flushInterval + Duration(milliseconds: jitterMs);
    }
    _timer = Timer(delay, _onTimer);
  }

  void _onTimer() {
    if (!_enabled || _disposed) return;
    unawaited(_flushThenArm());
  }

  Future<void> _flushThenArm() async {
    await flush();
    if (_enabled && _autoSchedule) _armNext();
  }

  Future<File> _resolveQueueFile() async {
    final dir = _supportDirectory != null
        ? await _supportDirectory()
        : await getApplicationSupportDirectory();
    if (!await dir.exists()) await dir.create(recursive: true);
    return File('${dir.path}${Platform.pathSeparator}analytics_queue.json');
  }

  Future<void> _loadQueue() async {
    final file = _queueFile;
    if (file == null || !await file.exists()) return;
    try {
      final raw = await file.readAsString();
      if (raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      for (final item in decoded) {
        if (item is Map) {
          _queue.add(Map<String, dynamic>.from(item));
        }
      }
      if (_queue.length > maxQueue) {
        _queue.removeRange(0, _queue.length - maxQueue);
      }
    } catch (_) {
      // A truncated/corrupt queue file is not worth failing startup over.
    }
  }

  void _schedulePersist() {
    if (_queueFile == null) return;
    _persistTimer?.cancel();
    _persistTimer = Timer(_persistDelay, () => unawaited(_persistNow()));
  }

  Future<void> _persistNow() async {
    final file = _queueFile;
    if (file == null) return;
    try {
      if (_queue.isEmpty) {
        if (await file.exists()) await file.delete();
        return;
      }
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode(_queue), flush: true);
      if (await file.exists()) await file.delete();
      await tmp.rename(file.path);
    } catch (_) {
      // Best-effort only.
    }
  }

  Future<void> _deleteQueueFile() async {
    final file = _queueFile;
    if (file == null) return;
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Best-effort only.
    }
  }

  /// Stops timers and persists the remaining queue. Used on shutdown/tests.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _persistTimer?.cancel();
    _persistTimer = null;
    if (observeLifecycle) {
      WidgetsBinding.instance.removeObserver(this);
    }
    await _persistNow();
    if (AnalyticsService.instance == this) AnalyticsService.instance = null;
  }

  static final RegExp _validName = RegExp(r'^[A-Za-z0-9_.-]{1,64}$');

  static String _newId() {
    final random = Random.secure();
    const hex = '0123456789abcdef';
    return List.generate(32, (_) => hex[random.nextInt(16)]).join();
  }

  static String _clip(String value, int max) =>
      value.length <= max ? value : value.substring(0, max);
}

/// Fires a pageview on named-route pushes and pops (the site's
/// pushState/popstate equivalent). Routes without a settings.name (direct
/// MaterialPageRoute pushes) are tracked by the screens' own initState calls.
class AnalyticsRouteObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _track(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _track(newRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // Returning to the previous screen is a pageview for THAT screen
    // (the site's popstate -> pageview).
    _track(previousRoute);
  }

  void _track(Route<dynamic>? route) {
    if (route is! PageRoute) return; // dialogs, bottom sheets
    final name = route.settings.name;
    if (name == null || name.isEmpty) return;
    AnalyticsService.instance?.pageview(name);
  }
}

/// One-line screen tracking helper: `trackScreen('/profile')` in a
/// screen's initState. Null-safe - no-op when analytics is off.
void trackScreen(String path) => AnalyticsService.instance?.pageview(path);

/// One-line event helper; null-safe and never throws.
void trackEvent(String name, {Map<String, dynamic>? props}) =>
    AnalyticsService.instance?.event(name, props: props);
