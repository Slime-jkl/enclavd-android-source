import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:enclavd/api/api_client.dart';
import 'package:enclavd/api/notifications_service.dart';

class _Store implements SessionStore {
  @override
  Future<void> clear() async {}

  @override
  Future<List<SessionCookie>> load() async => const [];

  @override
  Future<void> save(List<SessionCookie> cookies) async {}
}

/// A real-bundle payload exactly as api/v1/notifications.php emits it.
Map<String, dynamic> _bundle({
  int id = 12,
  String type = 'post-like',
  int contentId = 5,
  int commentId = 0,
  bool isDomain = false,
  bool read = false,
  String username = 'alice',
  int actors = 3,
  String preview = 'I&#039;m building a new thing',
  String image = 'gallery-1.jpg',
}) =>
    {
      'id': id,
      'comment_id': commentId,
      'is_domain': isDomain,
      'message': actors > 1
          ? '$username & ${actors - 1} others liked your post'
          : '$username liked your post',
      'content_type': type,
      'content_id': contentId,
      'from_user_id': 7,
      'from_username': username,
      'from_user_avatar': '/public/avatars/alice.png',
      'from_user_rank': 'Officer',
      'actor_count': actors,
      'read': read,
      'created_at': '2026-08-21 09:30:00',
      'other': null,
      'post_preview': {
        'content': preview,
        'image_url': image,
      },
    };

void main() {
  test('AppNotification.fromJson maps every bundle field', () {
    final n = AppNotification.fromJson(_bundle());
    expect(n.id, 12);
    expect(n.message, 'alice & 2 others liked your post');
    expect(n.contentType, 'post-like');
    expect(n.fromUserRank, 'Officer');
    expect(n.contentId, 5);
    expect(n.fromUserId, 7);
    expect(n.fromUsername, 'alice');
    expect(n.actorCount, 3);
    expect(n.read, isFalse);
    expect(n.createdAt, '2026-08-21 09:30:00');
    expect(n.postPreviewContent, 'I&#039;m building a new thing');
    expect(n.postPreviewImage, 'gallery-1.jpg');
    expect(n.isPostAttached, isTrue);
    expect(n.groupId, 5, reason: 'post-attached types group by POST id');
    expect(n.avatarUrl('https://enclavd.com'),
        'https://enclavd.com/public/avatars/alice.png');
    expect(n.previewImageUrl('https://enclavd.com'),
        'https://enclavd.com/public/gallery/gallery-1.jpg',
        reason: 'gallery previews are BARE filenames under /public/gallery/');
  });

  test('standalone types group by bundle id and tolerate missing preview', () {
    final json = _bundle(
      type: 'follow',
      contentId: 0,
      actors: 1,
      preview: '',
      image: '',
    )..remove('post_preview');
    final n = AppNotification.fromJson(json);
    expect(n.isPostAttached, isFalse);
    expect(n.groupId, 12, reason: 'standalone types group by bundle id');
    expect(n.previewImageUrl('https://enclavd.com'), isNull);
    expect(n.postPreviewContent, isEmpty);
  });

  test('read flags and numbers parse from mixed types', () {
    final n = AppNotification.fromJson(_bundle(
      id: 3,
      type: 'comment-mention',
      read: true,
      actors: 1,
    ));
    expect(n.read, isTrue);
    expect(n.isPostAttached, isTrue);
    expect(n.groupId, 5);
  });

  test('a comment notice carries the comment to land on', () {
    // Bundled: the row is the group's NEWEST, so this is the last comment.
    final n = AppNotification.fromJson(
        _bundle(id: 9, type: 'post-comment', commentId: 477, actors: 7));
    expect(n.commentId, 477);
    expect(n.hasComment, isTrue);
    expect(n.tapTarget, NotificationTarget.comments,
        reason: 'a feed post opens its comments ON the comment');
  });

  test('a domain post opens the thread instead', () {
    final n = AppNotification.fromJson(
        _bundle(type: 'comment-mention', commentId: 31, isDomain: true));
    expect(n.isDomain, isTrue);
    expect(n.tapTarget, NotificationTarget.thread);
  });

  test('a like carries no comment and stops at the post', () {
    final n = AppNotification.fromJson(_bundle(type: 'post-like'));
    expect(n.commentId, 0);
    expect(n.hasComment, isFalse);
    expect(n.tapTarget, NotificationTarget.post);
  });

  test('follow opens the profile; unrooted types open nothing', () {
    expect(AppNotification.fromJson(_bundle(type: 'follow')).tapTarget,
        NotificationTarget.profile);
    expect(
        AppNotification.fromJson(_bundle(type: 'user-management')).tapTarget,
        NotificationTarget.none);
  });

  test('comment-reply rides the post like the other comment notices', () {
    final n = AppNotification.fromJson(
        _bundle(id: 4, type: 'comment-reply', actors: 1));
    expect(n.isPostAttached, isTrue);
    expect(n.groupId, 5, reason: 'a reply groups on its post id');
  });

  test('a comment like lands on the comment it liked', () {
    final n = AppNotification.fromJson(
        _bundle(id: 7, type: 'comment-like', commentId: 471));
    expect(n.isPostAttached, isTrue);
    expect(n.hasComment, isTrue);
    expect(n.tapTarget, NotificationTarget.comments,
        reason: 'a feed comment opens its post ON the comment');
    expect(n.groupId, 5, reason: 'comment likes group on their post id');
  });

  test('a report reply opens the report thread', () {
    final n = AppNotification.fromJson(
        _bundle(id: 14, type: 'report-reply', contentId: 88, actors: 1));
    expect(n.isPostAttached, isFalse);
    expect(n.contentId, 88, reason: 'the report (ticket) id rides content_id');
    expect(n.groupId, 14, reason: 'a report notice is standalone');
    expect(n.tapTarget, NotificationTarget.report);
  });

  test('post-activity rides the post like the other comment notices', () {
    final n = AppNotification.fromJson(
        _bundle(id: 6, type: 'post-activity', actors: 3));
    expect(n.isPostAttached, isTrue);
    expect(n.groupId, 5,
        reason: 'a thread notice groups on its post id, replacing the older one');
  });

  group('over a real local socket', () {
    late HttpServer server;
    late ApiClient api;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      api = ApiClient(
        store: _Store(),
        apiBaseUrl: 'http://127.0.0.1:${server.port}',
      );
    });

    tearDown(() => server.close(force: true));

    Future<void> serve(Future<void> Function(HttpRequest req) handler) async {
      server.listen((req) async {
        try {
          await handler(req);
        } catch (e) {
          req.response.statusCode = 500;
          req.response.write('handler error: $e');
          await req.response.close();
        }
      });
    }

    test('list() sends ?list=1&limit=5 and parses the bundles', () async {
      final seen = <String>[];
      await serve((req) async {
        seen.add(req.uri.toString());
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'success': true,
          'notifications': [_bundle(), _bundle(id: 13, type: 'follow')],
        }));
        await req.response.close();
      });

      final items = await NotificationsService(api).list();
      expect(seen, ['/api/v1/notifications?list=1&limit=5']);
      expect(items, hasLength(2));
      expect(items.first.message, contains('alice'));
      expect(items.last.contentType, 'follow');
    });

    test('fetch() pages 20 at a time and walks back with before_id',
        () async {
      final seen = <String>[];
      await serve((req) async {
        seen.add(req.uri.query);
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'success': true,
          'notifications': [_bundle(id: 100)],
          'has_more': true,
          'last_id': 100,
        }));
        await req.response.close();
      });

      final service = NotificationsService(api);
      final first = await service.fetch();
      expect(first.items, hasLength(1));
      expect(first.hasMore, isTrue);
      expect(first.lastId, 100);

      final second = await service.fetch(beforeId: first.lastId);
      expect(second.items, hasLength(1));
      expect(seen, ['list=1&limit=20', 'list=1&limit=20&before_id=100']);
    });

    test('a server without paging stops at the first page', () async {
      await serve((req) async {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'success': true,
          'notifications': [_bundle(id: 7)],
        }));
        await req.response.close();
      });

      final page = await NotificationsService(api).fetch();
      expect(page.hasMore, isFalse);
      expect(page.lastId, 7, reason: 'the oldest row id is the fallback cursor');
    });

    test('unreadCount() hits the bare endpoint', () async {
      await serve((req) async {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'unread_count': 4}));
        await req.response.close();
      });
      expect(await NotificationsService(api).unreadCount(), 4);
    });

    test('markAllRead() POSTs the CSRF-guarded action', () async {
      final requests = <String>[];
      await serve((req) async {
        requests.add('${req.method} ${req.uri.path}');
        if (req.uri.path.startsWith('/feed')) {
          // The CSRF token lives in the rendered page meta (header.php).
          req.response.write(
              '<html><head><meta name="csrf-token" content="tok123"></head></html>');
        } else if (req.uri.path == '/api/v1/notifications') {
          final body = await utf8.decoder.bind(req).join();
          requests.add('body:$body');
          expect(req.headers.value('X-CSRF-Token'), 'tok123');
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({'success': true, 'unread_count': 0}));
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      await NotificationsService(api).markAllRead();
      expect(requests, contains('POST /api/v1/notifications'));
      expect(requests, contains('body:{"action":"mark_all_read"}'));
    });

    test('markRead() POSTs the swiped bundle ids and returns the count',
        () async {
      String? body;
      await serve((req) async {
        if (req.uri.path.startsWith('/feed')) {
          req.response.write(
              '<html><head><meta name="csrf-token" content="tok123"></head></html>');
        } else if (req.uri.path == '/api/v1/notifications') {
          body = await utf8.decoder.bind(req).join();
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({'success': true, 'unread_count': 2}));
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      expect(await NotificationsService(api).markRead([12, 13]), 2);
      expect(jsonDecode(body!), {'action': 'mark_read', 'ids': [12, 13]});
    });

    test('markRead() with no ids never touches the network', () async {
      var calls = 0;
      await serve((req) async {
        calls++;
        req.response.statusCode = 500;
        await req.response.close();
      });

      expect(await NotificationsService(api).markRead(const []), isNull);
      expect(calls, 0);
    });
  });
}
