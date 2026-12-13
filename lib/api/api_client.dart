import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';
import 'web_http_stub.dart' if (dart.library.html) 'web_http_html.dart';

/// A single session cookie: name and value. Flags (HttpOnly/Secure/
/// SameSite) are server-side protections, meaningless to a native client.
class SessionCookie {
  const SessionCookie({required this.name, required this.value});

  final String name;
  final String value;

  Map<String, String> toPrefsJson() => {'n': name, 'v': value};

  factory SessionCookie.fromPrefsJson(Map<String, dynamic> json) =>
      SessionCookie(name: json['n'] as String, value: json['v'] as String);
}

/// Thin storage seam so tests can run without the Flutter plugins layer.
abstract class SessionStore {
  Future<List<SessionCookie>> load();
  Future<void> save(List<SessionCookie> cookies);
  Future<void> clear();
}

/// Production store: SharedPreferences-backed, app-private.
class PrefsSessionStore implements SessionStore {
  static const String _prefsKey = 'enclavd_session_cookies';
  static const String _devicePrefsKey = 'enclavd_device_id';

  PrefsSessionStore(this._prefs);

  final SharedPreferences _prefs;

  /// This install's id: random once, then stable. Sent as X-Device-Id so a
  /// session row can be pinned to the install that minted it. Read straight
  /// from prefs (synchronous once the instance exists) so background isolates
  /// pin their requests to the same install. Not part of SessionStore: test
  /// fakes have no install identity.
  String deviceId() {
    final existing = _prefs.getString(_devicePrefsKey);
    if (existing != null && existing.length >= 16) return existing;
    final rnd = Random.secure();
    final id =
        List.generate(32, (_) => rnd.nextInt(16).toRadixString(16)).join();
    unawaited(_prefs.setString(_devicePrefsKey, id));
    return id;
  }

  @override
  Future<List<SessionCookie>> load() async {
    final raw = _prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => SessionCookie.fromPrefsJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> save(List<SessionCookie> cookies) async {
    // Never persist an empty jar: a transient read failure would wipe a
    // valid session.
    if (cookies.isEmpty) return;
    await _prefs.setString(
        _prefsKey, jsonEncode(cookies.map((c) => c.toPrefsJson()).toList()));
  }

  @override
  Future<void> clear() async {
    await _prefs.remove(_prefsKey);
  }
}

/// Client for THIS install: the stored session jar plus this install's id, so
/// a row minted here is not accepted from anywhere else.
ApiClient installApiClient(SharedPreferences prefs) {
  final store = PrefsSessionStore(prefs);
  return ApiClient(store: store, deviceId: store.deviceId());
}

/// Result of a raw HTTP exchange: status, headers we care about, body bytes.
class RawResponse {
  const RawResponse({
    required this.status,
    required this.setCookies,
    required this.location,
    required this.body,
  });

  final int status;
  final List<SessionCookie> setCookies;
  final String? location; // Location header (redirect target), if any
  final String body;
}

/// Thrown for non-2xx API responses with the server's message surfaced.
class ApiException implements Exception {
  const ApiException(this.message, {this.status});

  final String message;
  final int? status;

  @override
  String toString() => 'ApiException($status): $message';
}

/// Friendly, non-technical text for ANY caught error - the only way error
/// messages reach a member's eyes. ApiExceptions carry plain-language text
/// already; anything else gets the generic ask, never raw internals.
String friendlyErrorText(Object e) {
  if (e is ApiException && e.message.isNotEmpty) return e.message;
  return 'Something went wrong. Please try again.';
}

/// All api/v1 + legacy auth flows a native client needs.
///
/// The server agent-binds every login to the User-Agent sent at login; ANY
/// request with a different UA gets 401 AND destroys the session row, so
/// every request here goes out with AppConfig.userAgent. Two cookies travel
/// together (`sid` + `enclavd_sid`); Set-Cookie is captured on every
/// response and the jar persisted so sessions survive app restarts. A cookie
/// the server clears (Max-Age 0 / past expiry) is dropped from the jar, never
/// stored, because the expiry is what deletes it in a browser.
class ApiClient {
  ApiClient({
    required this.store,
    HttpClient Function()? httpClientFactory,
    String? apiBaseUrl,
    Duration? requestTimeout,
    Duration? uploadTimeout,
    int? retries,
    String? deviceId,
  })  : deviceId = deviceId ?? '',
        _httpClientFactory = httpClientFactory ?? _defaultHttpClient,
        _apiBaseUrl = apiBaseUrl ?? AppConfig.apiBaseUrl,
        _requestTimeout = requestTimeout ?? AppConfig.receiveTimeout,
        _uploadTimeout = uploadTimeout ?? AppConfig.uploadTimeout,
        _retries = retries ?? AppConfig.httpClientRetries {
    assert(!_apiBaseUrl.endsWith('/'), 'apiBaseUrl must not end with /');
  }

  final SessionStore store;
  final HttpClient Function() _httpClientFactory;
  final String _apiBaseUrl;

  /// Deadline for ONE attempt, whole round trip including the body read.
  final Duration _requestTimeout;

  /// Same, for requests that carry a body: an upload legitimately takes
  /// longer than a GET, so it gets the looser deadline.
  final Duration _uploadTimeout;

  /// Extra attempts for a failed GET (idempotent). POSTs never retry.
  final int _retries;

  static const Duration _retryDelay = Duration(milliseconds: 400);

  /// The API root this client talks to (used by services for URL building).
  String get apiBaseUrl => _apiBaseUrl;

  List<SessionCookie> _jar = const [];

  /// Per-install id sent as X-Device-Id; a session row is pinned to it.
  final String deviceId;

  static HttpClient _defaultHttpClient() {
    final client = HttpClient();
    client.userAgent = AppConfig.userAgent;
    client.connectionTimeout = AppConfig.connectTimeout;
    if (AppConfig.allowInsecureTls) {
      client.badCertificateCallback = (cert, host, port) => true;
    }
    return client;
  }

  /// Load the persisted jar into memory. Call once at app start.
  Future<void> restoreSession() async {
    _jar = await store.load();
  }

  List<SessionCookie> get sessionCookies => List.unmodifiable(_jar);

  /// The browser owns the session cookie on web (HttpOnly), so the Dart jar
  /// is always empty there. The server is the source of truth: /me is called
  /// and a 401 falls back to the login screen.
  bool get hasSession => kIsWeb || _jar.any((c) => c.name == 'enclavd_sid');

  /// Drops the in-memory jar AND the persisted store (logout / 401). The
  /// CSRF token dies with the PHP session too, so the memo is dropped.
  Future<void> clearSession() async {
    _jar = const [];
    _csrfToken = null;
    await store.clear();
  }

  /// GET of an HTML page (e.g. /login for login_token); follows same-host
  /// redirects (browser semantics).
  Future<RawResponse> getPage(String path, {Map<String, String>? query}) async {
    var current = path;
    var hop = 0;
    while (hop <= AppConfig.maxRedirects) {
      final resp = await _exchange(method: 'GET', path: current, query: query);
      if (resp.status >= 300 && resp.status < 400) {
        final target = _redirectTarget(resp);
        if (target == null) return resp; // cross-host: hand back the 3xx
        current = target;
        query = null;
        hop++;
        continue;
      }
      return resp;
    }
    throw const ApiException('Too many redirects');
  }

  /// POST of an HTML form (login / register legacy flows). Redirects are
  /// NOT followed: the auth flows encode their outcome in the 302 Location
  /// (to /feed = success, back to the form = failure + flash).
  Future<RawResponse> postForm(
    String path,
    Map<String, String> fields, {
    Map<String, String>? query,
    Map<String, String>? headers,
  }) =>
      _exchange(
        method: 'POST',
        path: path,
        query: query,
        formFields: fields,
        headers: headers,
        followRedirects: false,
      );

  /// Memoized CSRF token, parsed from the /feed meta tag on first use;
  /// form POSTs to api/v1 send it as the X-CSRF-Token header.
  Future<String?> fetchCsrfToken() async {
    _csrfToken ??= await _fetchCsrfToken();
    return _csrfToken;
  }

  /// POST of multipart/form-data, the same wire format the site's
  /// post_form.php uses; used by post create.
  Future<RawResponse> postFormMultipart(
    String path,
    Map<String, String> fields, {
    Map<String, String>? headers,
  }) =>
      _exchange(
        method: 'POST',
        path: path,
        formFields: fields,
        multipart: true,
        headers: headers,
        followRedirects: false,
      );

  /// GET against the JSON api/v1 (extensionless path).
  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, String>? query,
  }) async {
    final resp = await _exchange(method: 'GET', path: path, query: query);
    if (resp.status < 200 || resp.status >= 300) {
      throw ApiException(_messageFor(resp), status: resp.status);
    }
    try {
      final decoded = jsonDecode(resp.body);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    throw const ApiException('Something went wrong on our side. Please try again.');
  }

  /// POST of a JSON body. api/v1 gates state changes behind
  /// api_csrf_guard(), which accepts the X-CSRF-Token header; the token is
  /// memoized per session (stable until logout), and a 403 refetches and
  /// retries once.
  Future<Map<String, dynamic>> postJson(
    String path,
    Map<String, dynamic> body,
  ) async {
    // First call in the session: fetch the token before attempting.
    _csrfToken ??= await _fetchCsrfToken();

    final resp = await _postJsonOnce(path, body, _csrfToken);
    if (resp.status == 403) {
      // Token rotated or rejected: refetch and retry exactly once.
      _csrfToken = null;
      final retry = await _postJsonOnce(path, body, await _fetchCsrfToken());
      if (retry.status < 200 || retry.status >= 300) {
        throw ApiException(_messageFor(retry), status: retry.status);
      }
      return _decodeJson(retry);
    }
    if (resp.status < 200 || resp.status >= 300) {
      throw ApiException(_messageFor(resp), status: resp.status);
    }
    return _decodeJson(resp);
  }

  Future<RawResponse> _postJsonOnce(
    String path,
    Map<String, dynamic> body,
    String? csrfToken,
  ) =>
      _exchange(
        method: 'POST',
        path: path,
        headers: {
          HttpHeaders.contentTypeHeader: 'application/json; charset=utf-8',
          if (csrfToken != null && csrfToken.isNotEmpty)
            AppConfig.hdrCsrf: csrfToken,
        },
        jsonBody: body,
        followRedirects: false,
      );

  Map<String, dynamic> _decodeJson(RawResponse resp) {
    try {
      final decoded = jsonDecode(resp.body);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    throw const ApiException('Something went wrong on our side. Please try again.');
  }

  /// Friendly message for a non-2xx response: 4xx bodies carry real
  /// business messages; 5xx is our side breaking - never surface raw
  /// server text for those.
  String _messageFor(RawResponse resp) =>
      resp.status >= 500
          ? 'Something went wrong on our side. Please try again.'
          : _errorFrom(resp);

  /// POST returning decoded JSON regardless of status, so callers can read
  /// structured error payloads (e.g. register's {error, fields} map). Only
  /// transport failures throw; non-JSON bodies (e.g. an undeployed
  /// endpoint's 404 HTML) come back as {'error': 'Request failed (NNN)'}.
  Future<Map<String, dynamic>> postJsonRelaxed(
    String path,
    Map<String, dynamic> body,
  ) async {
    _csrfToken ??= await _fetchCsrfToken();
    var resp = await _postJsonOnce(path, body, _csrfToken);
    if (resp.status == 403) {
      // Token rotated or rejected: refetch and retry exactly once.
      _csrfToken = null;
      resp = await _postJsonOnce(path, body, await _fetchCsrfToken());
    }
    try {
      final decoded = jsonDecode(resp.body);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return {'error': 'Request failed (${resp.status})'};
  }

  /// Memoized CSRF token (from any page's rendered meta tag). Null until
  /// first fetched; a 403 from postJson clears it and refetches once.
  String? _csrfToken;

  /// Parses the CSRF token from a page's meta tag (header.php emits it on
  /// every page).
  Future<String?> _fetchCsrfToken() async {
    // The trailing slash matters: /feed answers 301, and a redirect that is not
    // followed leaves no meta to scrape, which strands every POST without a token.
    final resp = await getPage('/feed/');
    if (resp.status != 200) return null;
    final match = RegExp(
      r'<meta\s+name="csrf-token"\s+content="([^"]+)"',
    ).firstMatch(resp.body);
    _csrfToken = match?.group(1);
    return _csrfToken;
  }

  /// Bounded, self-retrying exchange: builds the request, sends the jar,
  /// captures Set-Cookie. Form POSTs pass followRedirects false so the 302
  /// Location survives to the caller (the login/register outcome signal).
  ///
  /// Every attempt is capped by [_requestTimeout] for the WHOLE round trip
  /// (headers AND body), and a GET gets [_retries] fresh attempts on a new
  /// socket.
  ///
  /// Why: a response whose headers arrive but whose body never finishes - a
  /// dropped mobile connection, a NAT mapping that went away - used to hang
  /// the caller forever. Nothing threw, so nothing was reported, and the
  /// screens awaiting the fetch sat on their loading skeleton with no error
  /// and no retry: "opens blank, then works on the next try". A new attempt
  /// usually lands on a healthy connection, so the retry is what the user
  /// sees instead of the empty screen.
  Future<RawResponse> _exchange({
    required String method,
    required String path,
    Map<String, String>? query,
    Map<String, String>? formFields,
    Map<String, String>? headers,
    Map<String, dynamic>? jsonBody,
    bool multipart = false,
    bool followRedirects = true,
    int hop = 0,
  }) async {
    final attempts = method == 'GET' ? _retries + 1 : 1;
    final deadline = method == 'GET' ? _requestTimeout : _uploadTimeout;
    for (var attempt = 1; ; attempt++) {
      // Web requests go through the browser transport; constructing an
      // HttpClient there would touch dart:io's Platform.version and throw.
      final client = kIsWeb ? null : _httpClientFactory();
      try {
        return await _exchangeOnce(
          client: client,
          method: method,
          path: path,
          query: query,
          formFields: formFields,
          headers: headers,
          jsonBody: jsonBody,
          multipart: multipart,
          hop: hop,
        ).timeout(deadline);
      } on SocketException {
        if (attempt >= attempts) break;
      } on HttpException {
        if (attempt >= attempts) break;
      } on TimeoutException {
        if (attempt >= attempts) break;
      } finally {
        // Closed here, not in _exchangeOnce: an attempt that ran out of
        // time must lose its socket before the retry opens another one.
        client?.close(force: true);
      }
      debugPrint('api: retry $attempt/$attempts $method $path');
      await Future<void>.delayed(_retryDelay);
    }
    // Friendly, non-technical: raw socket messages leak internals.
    throw const ApiException('No network. Check your connection and try again.');
  }

  /// One round trip on [client]. Transport errors are left to the caller
  /// ([_exchange]) to judge; business errors (too many redirects) throw here.
  Future<RawResponse> _exchangeOnce({
    required HttpClient? client,
    required String method,
    required String path,
    Map<String, String>? query,
    Map<String, String>? formFields,
    Map<String, String>? headers,
    Map<String, dynamic>? jsonBody,
    bool multipart = false,
    int hop = 0,
  }) async {
    if (hop > AppConfig.maxRedirects) {
      throw const ApiException('Too many redirects');
    }

    final uri = _uriFor(path, query);
    if (kIsWeb) {
      return _exchangeOnceWeb(
        method: method,
        uri: uri,
        formFields: formFields,
        headers: headers,
        jsonBody: jsonBody,
        multipart: multipart,
      );
    }
    final request = await client!.openUrl(method, uri);
    request.followRedirects = false;
    if (_jar.isNotEmpty) {
      request.headers.set(
        AppConfig.hdrCookie,
        _jar.map((c) => '${c.name}=${c.value}').join('; '),
      );
    }
    final device = deviceId;
    if (device.isNotEmpty) {
      request.headers.set(AppConfig.hdrDeviceId, device);
    }
    headers?.forEach(request.headers.set);
    if (formFields != null) {
      if (multipart) {
        final boundary = 'enclavd_${DateTime.now().microsecondsSinceEpoch}';
        request.headers.contentType = ContentType(
          'multipart',
          'form-data',
          parameters: {'boundary': boundary},
        );
        final body = _buildMultipartBody(formFields, boundary);
        request.contentLength = body.length;
        request.add(body);
      } else {
        request.headers.contentType = ContentType(
            'application', 'x-www-form-urlencoded',
            charset: 'utf-8');
        // Explicit Content-Length: without it dart:io sends chunked,
        // and PHP-FPM does not deliver large chunked bodies intact -
        // json_decode/api_input() sees an empty body and the endpoint
        // answers "Unknown action". (Reproduced Aug 2026: 16MB chunked
        // -> 400; same body with Content-Length -> 200.)
        final encoded = const UrlQueryEncoder().encode(formFields);
        request.contentLength = utf8.encode(encoded).length;
        request.write(encoded);
      }
    }
    if (jsonBody != null) {
      final encoded = jsonEncode(jsonBody);
      request.contentLength = utf8.encode(encoded).length;
      request.write(encoded);
    }

    // First byte still gets its own (tighter) deadline, so a POST that
    // never reaches a server fails in receiveTimeout, not uploadTimeout.
    final response = await request.close().timeout(AppConfig.receiveTimeout);
    // Capture Set-Cookie (multiple may be present). A header that CLEARS the
    // cookie (Max-Age 0, past expiry, empty or the "deleted" placeholder PHP
    // writes) removes it from the jar: a browser deletes it on that expiry, so
    // storing the value would keep sending a dead session.
    final setCookies = <SessionCookie>[];
    final cleared = <String>{};
    for (final raw
        in response.headers[HttpHeaders.setCookieHeader] ?? <String>[]) {
      final pair = raw.split(';').first;
      final eq = pair.indexOf('=');
      if (eq <= 0) continue;
      final name = pair.substring(0, eq).trim();
      final value = pair.substring(eq + 1).trim();
      if (_isClearHeader(raw, value)) {
        cleared.add(name);
      } else {
        setCookies.add(SessionCookie(name: name, value: value));
      }
    }
    if (setCookies.isNotEmpty || cleared.isNotEmpty) {
      var changed = _dropCookies(cleared);
      if (setCookies.isNotEmpty && _mergeCookies(setCookies)) changed = true;
      if (changed) {
        // Persist immediately so a valid session survives app restarts, and
        // empty the store outright when the jar did (save() keeps the last
        // non-empty jar on purpose).
        if (_jar.isEmpty) {
          await store.clear();
        } else {
          await store.save(_jar);
        }
      }
    }

    final body = await response.transform(utf8.decoder).join();
    final location = response.headers.value('location');
    final status = response.statusCode;

    return RawResponse(
      status: status,
      setCookies: setCookies,
      location: location,
      body: body,
    );
  }

  /// Browser round trip. Redirects are followed by the browser and the
  /// final URL is turned into a synthetic Location header: the native auth
  /// flows read that 302 target to tell success (/feed) from failure
  /// (/login), and on the web the final URL carries the same information.
  /// Cookies are deliberately not touched: the browser owns them.
  Future<RawResponse> _exchangeOnceWeb({
    required String method,
    required Uri uri,
    Map<String, String>? formFields,
    Map<String, String>? headers,
    Map<String, dynamic>? jsonBody,
    required bool multipart,
  }) async {
    final requestHeaders = <String, String>{};
    final device = deviceId;
    if (device.isNotEmpty) requestHeaders[AppConfig.hdrDeviceId] = device;
    headers?.forEach((k, v) => requestHeaders[k] = v);

    Object? body;
    if (formFields != null) {
      if (multipart) {
        final boundary = 'enclavd_${DateTime.now().microsecondsSinceEpoch}';
        requestHeaders['Content-Type'] =
            'multipart/form-data; boundary=$boundary';
        body = Uint8List.fromList(_buildMultipartBody(formFields, boundary));
      } else {
        requestHeaders['Content-Type'] =
            'application/x-www-form-urlencoded; charset=utf-8';
        body = const UrlQueryEncoder().encode(formFields);
      }
    } else if (jsonBody != null) {
      requestHeaders['Content-Type'] = 'application/json; charset=utf-8';
      body = jsonEncode(jsonBody);
    }

    debugPrint('webhttp: $method ${uri.toString()}');
    final WebReply reply;
    try {
      reply = await webHttpRequest(
        method: method,
        url: uri,
        headers: requestHeaders,
        body: body,
        timeout: _requestTimeout,
      );
    } catch (e) {
      debugPrint('webhttp: request threw ${e.runtimeType}: $e');
      rethrow;
    }
    debugPrint('webhttp: reply ${reply.status} ${reply.finalUrl}');

    String? location;
    final requested = uri.path.isEmpty ? '/' : uri.path;
    final landed = Uri.tryParse(reply.finalUrl);
    if (landed != null && landed.path.isNotEmpty && landed.path != requested) {
      location = landed.path + (landed.hasQuery ? '?${landed.query}' : '');
    }

    return RawResponse(
      status: reply.status,
      setCookies: const <SessionCookie>[],
      location: location,
      body: reply.body,
    );
  }

  /// Same-host redirect target for a response, or null when it should not
  /// be followed. Legacy endpoints redirect with RELATIVE Locations
  /// (header('Location: login') - no leading slash); without normalization
  /// `$base$location` would parse as a different host and never be
  /// followed.
  String? _redirectTarget(RawResponse resp) {
    final location = resp.location;
    if (location == null) return null;
    final base = Uri.parse(_apiBaseUrl);
    final target = location.startsWith('http')
        ? Uri.parse(location)
        : Uri.parse('$base${location.startsWith('/') ? location : '/$location'}');
    if (target.host != base.host) return null;
    return '${target.path}${target.hasQuery ? '?${target.query}' : ''}';
  }

  /// True when a Set-Cookie header is the server clearing the cookie: a
  /// non-positive Max-Age, an expiry already past, or an empty/"deleted" value.
  static bool _isClearHeader(String raw, String value) {
    if (value.isEmpty || value == 'deleted') return true;

    final lower = raw.toLowerCase();
    final maxAge = RegExp(r'max-age=\s*(-?\d+)').firstMatch(lower);
    if (maxAge != null && int.parse(maxAge.group(1)!) <= 0) return true;

    final expires = RegExp(r'expires=\s*([^;]+)').firstMatch(lower);
    if (expires != null) {
      try {
        if (!HttpDate.parse(expires.group(1)!.trim()).isAfter(DateTime.now())) {
          return true;
        }
      } catch (_) {
        // Unreadable expiry: keep the cookie rather than guess.
      }
    }
    return false;
  }

  /// Drops the named cookies. Returns true when the jar changed.
  bool _dropCookies(Set<String> names) {
    if (names.isEmpty) return false;
    final next = _jar.where((c) => !names.contains(c.name)).toList();
    if (next.length == _jar.length) return false;
    _jar = next;
    return true;
  }

  /// Merges fresh cookies into the jar. Returns true when the jar changed
  /// (new name or changed value) so the caller knows to persist it.
  bool _mergeCookies(List<SessionCookie> fresh) {
    final map = <String, String>{
      for (final c in _jar) c.name: c.value,
      for (final c in fresh) c.name: c.value,
    };
    final next = [
      for (final e in map.entries) SessionCookie(name: e.key, value: e.value)
    ];
    if (next.length != _jar.length) {
      _jar = next;
      return true;
    }
    for (var i = 0; i < next.length; i++) {
      if (next[i].value != _jar[i].value) {
        _jar = next;
        return true;
      }
    }
    return false;
  }

  Uri _uriFor(String path, Map<String, String>? query) {
    final base = Uri.parse(_apiBaseUrl);
    // The path may already carry a query string (redirect targets); split
    // it so we never double-encode.
    var p = path;
    var q = query;
    final question = p.indexOf('?');
    if (question >= 0) {
      final embedded = Uri.splitQueryString(p.substring(question + 1));
      p = p.substring(0, question);
      q = {...embedded, ...?q};
    }
    final queryString = q == null ? null : Uri(queryParameters: q).query;
    // A same-origin web build has an empty base: build a path-only URI.
    // Passing empty scheme+host to Uri() yields '///path', which the browser
    // reads as a host and fails with ERR_NAME_NOT_RESOLVED.
    if (base.scheme.isEmpty && base.host.isEmpty) {
      return Uri(path: p, query: queryString);
    }
    return Uri(
      scheme: base.scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: p,
      query: queryString,
    );
  }

  /// RFC 2046 multipart body, text-only parts: the image travels as base64
  /// inside `image_data`, exactly like the site's ied output.
  List<int> _buildMultipartBody(Map<String, String> fields, String boundary) {
    final buf = BytesBuilder();
    void write(String s) => buf.add(utf8.encode(s));
    fields.forEach((key, value) {
      write('--$boundary\r\n');
      write('Content-Disposition: form-data; name="$key"\r\n\r\n');
      write(value);
      write('\r\n');
    });
    write('--$boundary--\r\n');
    return buf.takeBytes();
  }

  String _errorFrom(RawResponse resp) {
    try {
      final decoded = jsonDecode(resp.body);
      if (decoded is Map<String, dynamic> && decoded['error'] is String) {
        return decoded['error'] as String;
      }
    } catch (_) {}
    if (resp.body.trim().isNotEmpty && resp.body.trim().length < 200) {
      return resp.body.trim();
    }
    return 'Request failed (${resp.status})';
  }
}

/// Tiny form-url-encoder (keeps the dependency tree at zero).
class UrlQueryEncoder {
  const UrlQueryEncoder();

  String encode(Map<String, String> fields) => fields.entries
      .map((e) =>
          '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
      .join('&');
}
