import 'dart:convert';
import 'dart:io';

import 'package:enclavd/services/analytics_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// AnalyticsService against a REAL local HttpServer. The service must queue
/// events locally and upload whole batches as JSON to api/v1/app_events.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HttpServer server;
  late List<HttpRequest> requests;
  late List<Map<String, dynamic>> bodies;
  late int responseStatus;
  late Directory tempDir;

  setUp(() async {
    // flutter_test replaces HttpClient with a mock that answers 400; these
    // tests exercise the real socket path against a loopback server.
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    requests = [];
    bodies = [];
    responseStatus = HttpStatus.ok;
    tempDir = await Directory.systemTemp.createTemp('enclavd_analytics_test');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      requests.add(req);
      final raw = await utf8.decoder.bind(req).join();
      bodies.add(jsonDecode(raw) as Map<String, dynamic>);
      req.response.statusCode = responseStatus;
      await req.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<AnalyticsService> service({String? name}) async {
    final s = AnalyticsService(
      endpoint: 'http://127.0.0.1:${server.port}/api/v1/app_events',
      domain: 'enclavd.com',
      userAgent: 'EnclavdNative/2.5.1',
      appVersion: '2.5.1',
      flavor: 'play',
      platform: 'android',
      observeLifecycle: false,
      supportDirectory: () async => tempDir,
      queueFile: File('${tempDir.path}/${name ?? 'queue'}.json'),
    );
    await s.start(schedule: false);
    return s;
  }

  Future<void> settle([int ms = 80]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  List<Map<String, dynamic>> lastEvents() =>
      (bodies.last['events'] as List).cast<Map<String, dynamic>>();

  test('events stay local until flush and arrive as one JSON batch', () async {
    final s = await service();
    addTearDown(s.dispose);
    s.event('post_like', props: {'post_id': 42, 'liked': true});
    s.event('comment_created', props: {'post_id': 42});
    await settle();
    expect(requests, isEmpty, reason: 'nothing should leave before a flush');

    await s.flush();
    expect(requests.length, 1);
    final req = requests.single;
    expect(req.method, 'POST');
    expect(req.uri.path, '/api/v1/app_events');
    expect(req.headers.contentType?.mimeType, 'application/json');
    final events = lastEvents();
    expect(events.map((e) => e['n']), ['post_like', 'comment_created']);
    final first = events.first;
    expect(first['p'], {'post_id': 42, 'liked': true});
    expect(first['ts'], isA<int>());
    expect(first['sid'], isA<String>());
    expect(first['aid'], isA<String>());
    expect(first['v'], '2.5.1');
    expect(first['fl'], 'play');
    expect(first['pl'], 'android');
    expect(first['d'], 'enclavd.com');
    expect(first['u'], 'https://enclavd.com/');
  });

  test('pageview is enriched, debounced and closed with dwell', () async {
    final s = await service();
    addTearDown(s.dispose);
    s.pageview('/feed');
    s.pageview('/feed'); // duplicate within debounce window
    s.pageview('/profile');
    s.pageview('/profile'); // same screen, keep dwell
    await s.flush();

    final events = lastEvents();
    expect(events.map((e) => e['n']), ['pageview', 'screen_exit', 'pageview']);
    expect(events[0]['u'], 'https://enclavd.com/feed');
    expect(events[0]['p']['screen'], '/feed');
    expect(events[1]['p']['screen'], '/feed');
    expect(events[1]['p']['dwell_ms'], greaterThanOrEqualTo(0));
    expect(events[2]['u'], 'https://enclavd.com/profile');
  });

  test('custom event rejects bad names and non-scalar props', () async {
    final s = await service();
    addTearDown(s.dispose);
    s.event('bad name!');
    s.event('good_event', props: {
      'ok': 'yes',
      'count': 3,
      'nested': {'a': 1},
      'list': [1, 2],
    });
    await s.flush();
    final events = lastEvents();
    expect(events.map((e) => e['n']), ['good_event']);
    expect(events.single['p'], {'ok': 'yes', 'count': 3});
  });

  test('queue survives a failed upload and retries later', () async {
    responseStatus = HttpStatus.internalServerError;
    final s = await service();
    addTearDown(s.dispose);
    s.event('post_like', props: {'post_id': 7});
    await s.flush();
    expect(requests.length, 1);
    expect(requests.first.headers.contentType?.mimeType, 'application/json');

    responseStatus = HttpStatus.ok;
    await s.flush(force: true);
    expect(requests.length, 2);
    expect(lastEvents().single['n'], 'post_like');
  });

  test('queued events persist to disk and are sent after restart', () async {
    responseStatus = HttpStatus.internalServerError;
    final first = await service(name: 'persist');
    first.event('offline_event', props: {'n': 1});
    await first.flush();
    await first.dispose();

    responseStatus = HttpStatus.ok;
    final second = await service(name: 'persist');
    addTearDown(second.dispose);
    await second.flush();
    expect(lastEvents().single['n'], 'offline_event');
  });

  test('flush drains large queues in bounded batches', () async {
    final s = await service();
    addTearDown(s.dispose);
    for (var i = 0; i < 120; i++) {
      s.event('evt', props: {'i': i});
    }
    await s.flush();
    expect(requests.length, 3);
    expect(lastEvents(), isNotEmpty);
    final counts = bodies.map((b) => (b['events'] as List).length).toList();
    expect(counts, [50, 50, 20]);
  });

  test('opt-out clears the queue and ignores new events', () async {
    final s = await service();
    addTearDown(s.dispose);
    s.event('before_opt_out');
    await s.setEnabled(false);
    expect(s.isEnabled, isFalse);
    s.event('after_opt_out');
    await s.flush(force: true);
    expect(requests, isEmpty);
  });

  test('error events are queued without breaking the UI', () async {
    final s = await service();
    addTearDown(s.dispose);
    s.error('boom', stack: 'trace', screen: '/feed');
    await s.flush();
    final event = lastEvents().single;
    expect(event['n'], 'app_error');
    expect(event['p']['message'], 'boom');
    expect(event['p']['stack'], 'trace');
    expect(event['p']['screen'], '/feed');
  });

  test('lifecycle emits session start, screen dwell and background', () async {
    final s = await service();
    addTearDown(s.dispose);
    s.didChangeAppLifecycleState(AppLifecycleState.resumed);
    s.pageview('/feed');
    s.didChangeAppLifecycleState(AppLifecycleState.paused);
    // Leaving the app kicks off its own flush; wait for that upload.
    for (var i = 0; i < 50 && bodies.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final names = lastEvents().map((e) => e['n']).toList();
    expect(names, ['app_open', 'pageview', 'screen_exit', 'app_background']);
    final background = lastEvents().last;
    expect(background['p']['foreground_ms'], greaterThanOrEqualTo(0));
  });

  group('AnalyticsRouteObserver', () {
    test('tracks named routes as pageviews', () async {
      final s = await service();
      addTearDown(() async {
        await s.dispose();
        AnalyticsService.instance = null;
      });
      AnalyticsService.instance = s;
      final observer = AnalyticsRouteObserver();
      final route = MaterialPageRoute<void>(
        builder: (_) => const SizedBox.shrink(),
        settings: const RouteSettings(name: '/feed'),
      );
      observer.didPush(route, null);
      await s.flush();
      expect(lastEvents().single['u'], 'https://enclavd.com/feed');
    });

    test('ignores unnamed routes (screens track themselves)', () async {
      final s = await service();
      addTearDown(s.dispose);
      AnalyticsService.instance = s;
      addTearDown(() => AnalyticsService.instance = null);
      final observer = AnalyticsRouteObserver();
      final route = MaterialPageRoute<void>(
        builder: (_) => const SizedBox.shrink(),
      );
      observer.didPush(route, null);
      await s.flush();
      expect(requests, isEmpty);
    });

    test('pop fires a pageview for the previous route', () async {
      final s = await service();
      addTearDown(() async {
        await s.dispose();
        AnalyticsService.instance = null;
      });
      AnalyticsService.instance = s;
      final observer = AnalyticsRouteObserver();
      final feed = MaterialPageRoute<void>(
        builder: (_) => const SizedBox.shrink(),
        settings: const RouteSettings(name: '/feed'),
      );
      final profile = MaterialPageRoute<void>(
        builder: (_) => const SizedBox.shrink(),
        settings: const RouteSettings(name: '/profile'),
      );
      observer.didPush(feed, null);
      observer.didPush(profile, feed);
      observer.didPop(profile, feed);
      await s.flush();
      final last = lastEvents().last;
      expect(last['n'], 'pageview');
      expect(last['u'], 'https://enclavd.com/feed');
    });

    test('ignores non-PageRoutes (dialogs, sheets)', () async {
      final s = await service();
      addTearDown(s.dispose);
      AnalyticsService.instance = s;
      addTearDown(() => AnalyticsService.instance = null);
      final observer = AnalyticsRouteObserver();
      final dialog = _FakeRoute(settings: const RouteSettings(name: '/x'));
      observer.didPush(dialog, null);
      await s.flush();
      expect(requests, isEmpty);
    });
  });
}

/// Minimal non-PageRoute stub (dialogs/sheets are not PageRoutes).
class _FakeRoute extends TransitionRoute<dynamic> {
  _FakeRoute({required super.settings});

  @override
  Iterable<OverlayEntry> createOverlayEntries() => <OverlayEntry>[];

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  bool get opaque => false;

  @override
  bool get popGestureEnabled => false;
}
