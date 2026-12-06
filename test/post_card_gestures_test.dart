import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:enclavd/api/api_client.dart';
import 'package:enclavd/api/feed_service.dart';
import 'package:enclavd/api/social_service.dart';
import 'package:enclavd/services/sound_service.dart';
import 'package:enclavd/theme/enclavd_theme.dart';
import 'package:enclavd/widgets/post_card.dart';

Post _post({
  int id = 1,
  int likeCount = 0,
  bool userLiked = false,
  String content = 'hello world',
  String? image,
  int commentCount = 0,
  bool owner = false,
  String? editedAt,
  String? feedReason,
}) =>
    Post.fromJson({
      'id': id,
      'author_id': 2,
      'content': content,
      'created_at': '2026-08-20 09:00:00',
      'edited_at': editedAt,
      'feed_score': 1.5,
      'feed_reason': feedReason,
      'like_count': likeCount,
      'comment_count': commentCount,
      'user_liked': userLiked,
      'warning_count': 0,
      'username': 'Dev',
      'profile_picture_url': '/a.png',
      'personality_type': null,
      'is_active': 'true',
      'rank': 'Member',
      'image': image,
      'is_owner': owner,
    });

class _FakeSocial extends SocialService {
  _FakeSocial() : super(_noopClient());

  static ApiClient _noopClient() =>
      ApiClient(store: _NoopStore(), apiBaseUrl: 'https://example.com');

  int toggleCalls = 0;
  int likerCalls = 0;
  int igniteCalls = 0;
  bool respondLiked = true;
  int respondCount = 1;

  @override
  Future<LikeResult> toggleLike(int postId) async {
    toggleCalls++;
    return LikeResult(
      action: respondLiked ? 'liked' : 'unliked',
      likeCount: respondCount,
    );
  }

  @override
  Future<IgniteResult> ignite(int postId) async {
    igniteCalls++;
    return const IgniteResult(status: 'ignited', igniteCount: 1);
  }

  @override
  Future<List<Liker>> likers(int postId) async {
    likerCalls++;
    return [
      const Liker(
        id: 1,
        username: 'Dev',
        profilePictureUrl: '/a.png',
        personalityType: null,
        rank: 'Member',
        likedAt: 'August 20, 2026 at 9:00 AM',
      ),
    ];
  }
}

class _NoopStore implements SessionStore {
  @override
  Future<void> clear() async {}

  @override
  Future<List<SessionCookie>> load() async => const [];

  @override
  Future<void> save(List<SessionCookie> cookies) async {}
}

Finder heart() => find.byKey(const ValueKey('like-heart'));

void main() {
  setUp(() => SoundService.muted = true);
  tearDown(() => SoundService.muted = false);

  Future<_FakeSocial> pumpPost(WidgetTester tester, Post post) async {
    final social = _FakeSocial();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildEnclavdTheme(),
        home: Scaffold(
          body: PostCard(
            post: post,
            apiBaseUrl: 'https://example.com',
            social: social,
          ),
        ),
      ),
    );
    return social;
  }

  group('post drawer', () {
    Future<void> pumpOwned(
      WidgetTester tester,
      Post post, {
      void Function(Post)? onEdit,
      void Function(Post)? onDelete,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildEnclavdTheme(),
          home: Scaffold(
            body: PostCard(
              post: post,
              apiBaseUrl: 'https://example.com',
              social: _FakeSocial(),
              onEditPost: onEdit,
              onDeletePost: onDelete,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets('long press opens the drawer with the id and both stamps', (
      tester,
    ) async {
      Post? edited;
      Post? deleted;
      await pumpOwned(
        tester,
        _post(id: 218, owner: true, editedAt: '2026-08-21 11:30:00'),
        onEdit: (p) => edited = p,
        onDelete: (p) => deleted = p,
      );

      await tester.longPress(find.text('hello world'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Post #218'), findsOneWidget);
      expect(find.textContaining('Posted '), findsOneWidget);
      expect(find.textContaining('Edited '), findsOneWidget);

      await tester.tap(find.text('Edit post'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(edited?.id, 218);
      expect(deleted, isNull);
    });

    testWidgets('a never-edited post shows no edited stamp', (tester) async {
      await pumpOwned(tester, _post(id: 7, owner: true), onEdit: (_) {});
      await tester.longPress(find.text('hello world'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Post #7'), findsOneWidget);
      expect(find.textContaining('Edited '), findsNothing);
      expect(find.text('Delete post'), findsNothing); // no handler passed
    });

    testWidgets('someone else\'s post gets the stamps and no actions', (
      tester,
    ) async {
      await pumpOwned(tester, _post(id: 9), onEdit: (_) {}, onDelete: (_) {});
      await tester.longPress(find.text('hello world'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Post #9'), findsOneWidget);
      expect(find.text('Edit post'), findsNothing);
      expect(find.text('Delete post'), findsNothing);
    });

    testWidgets('owners get a visible menu button that opens the drawer', (
      tester,
    ) async {
      await pumpOwned(tester, _post(id: 77, owner: true), onEdit: (_) {});
      expect(
        find.byTooltip('Post options'),
        findsOneWidget,
        reason: 'the gesture is not the only way into the drawer',
      );

      await tester.tap(find.byTooltip('Post options'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Post #77'), findsOneWidget);
      expect(find.text('Edit post'), findsOneWidget);
    });

    testWidgets('someone else\'s post has no menu button', (tester) async {
      await pumpOwned(tester, _post(id: 9), onEdit: (_) {}, onDelete: (_) {});
      expect(find.byTooltip('Post options'), findsNothing);
    });

    testWidgets('feed reason explains the post and mute author reports it', (
      tester,
    ) async {
      final calls = <String>[];
      final post = _post(
        id: 42,
        feedReason: 'You follow this author',
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: buildEnclavdTheme(),
          home: Scaffold(
            body: PostCard(
              post: post,
              apiBaseUrl: 'https://example.com',
              social: _FakeSocial(),
              onFeedFeedback: (targetType, targetId, action) =>
                  calls.add('$targetType:$targetId:$action'),
            ),
          ),
        ),
      );
      await tester.longPress(find.text('hello world'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Why this post?'), findsOneWidget);
      expect(find.text('Mute @Dev'), findsOneWidget);

      await tester.tap(find.text('Why this post?'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('You follow this author'), findsOneWidget);

      await tester.tap(find.text('OK'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.longPress(find.text('hello world'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.ensureVisible(find.text('Mute @Dev'));
      await tester.tap(find.text('Mute @Dev'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(calls, ['author:2:hide']);
      expect(find.text('hello world'), findsNothing);
    });
  });

  group('like gestures', () {
    testWidgets('tap on an UNLIKED heart teaches the drag instead of liking', (
      tester,
    ) async {
      final social = await pumpPost(tester, _post());

      await tester.tap(heart());
      // The ancestor double-tap recognizer delays single taps ~300ms.
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));

      expect(
        social.toggleCalls,
        0,
        reason: 'a plain tap on the heart must never like; likes are dragged',
      );
      expect(
        find.text('Drag the heart onto the post to like it'),
        findsOneWidget,
        reason: 'the tap shows the how-to-like hint',
      );
      expect(find.textContaining('Likes'), findsNothing);

      // The hint clears itself after the site's ~2.2s window.
      await tester.pump(const Duration(milliseconds: 2300));
      await tester.pump();
      expect(
        find.text('Drag the heart onto the post to like it'),
        findsNothing,
      );
    });

    testWidgets('tap on a LIKED heart unlikes', (tester) async {
      final social = await pumpPost(
        tester,
        _post(likeCount: 1, userLiked: true),
      );
      social.respondLiked = false;
      social.respondCount = 0;

      await tester.tap(heart());
      // Unlike is instant: it fires on pointer-up instead of waiting out the
      // ancestor double-tap window.
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        social.toggleCalls,
        1,
        reason: 'tap on a liked heart unlikes immediately',
      );

      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));

      expect(
        social.toggleCalls,
        1,
        reason: 'the delayed arena tap must not toggle a second time',
      );
      expect(
        find.textContaining('Likes'),
        findsNothing,
        reason: 'count reconciled to 0',
      );
    });

    testWidgets('double-tap on the post likes it', (tester) async {
      final social = await pumpPost(tester, _post());

      await tester.tap(find.byType(PostCard));
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(find.byType(PostCard));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));

      expect(social.toggleCalls, 1, reason: 'double-tap likes (like-only)');
    });

    testWidgets('double-tap on an already-liked post never unlikes', (
      tester,
    ) async {
      final social = await pumpPost(
        tester,
        _post(likeCount: 1, userLiked: true),
      );

      await tester.tap(find.byType(PostCard));
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(find.byType(PostCard));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));

      expect(
        social.toggleCalls,
        0,
        reason: 'double-tap is like-only, never an unlike',
      );
      expect(find.text('1 Likes'), findsOneWidget);
    });
  });

  group('refresh reconciliation (feed cards are keyed by post id)', () {
    testWidgets('a reloaded Post updates card counts and liked state', (
      tester,
    ) async {
      final social = _FakeSocial();
      Future<void> pump(Post post) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildEnclavdTheme(),
            home: Scaffold(
              body: PostCard(
                // Same key the feed uses: a refresh reuses the State, so
                // only didUpdateWidget can surface the fresh numbers.
                key: ValueKey(post.id),
                post: post,
                apiBaseUrl: 'https://example.com',
                social: social,
              ),
            ),
          ),
        );
      }

      await pump(_post(likeCount: 2, commentCount: 1));
      expect(find.text('2 Likes'), findsOneWidget);
      expect(
        tester.widget<FaIcon>(heart()).color,
        EnclavdPalette.dark.textSecondary,
      );

      // Pull-to-refresh returns the same id with server-fresh numbers.
      await pump(_post(likeCount: 5, userLiked: true, commentCount: 3));
      expect(
        find.text('5 Likes'),
        findsOneWidget,
        reason: 'fresh like count adopted after refresh',
      );
      expect(find.text('2 Likes'), findsNothing);
      expect(
        find.text('3'),
        findsOneWidget,
        reason: 'fresh comment count adopted after refresh',
      );
      expect(
        tester.widget<FaIcon>(heart()).color,
        EnclavdPalette.dark.likeActive,
        reason: 'fresh liked state adopted after refresh',
      );

      // Another refresh: someone unliked meanwhile.
      await pump(_post(likeCount: 4, userLiked: false, commentCount: 3));
      expect(find.text('4 Likes'), findsOneWidget);
      expect(find.text('5 Likes'), findsNothing);
      expect(
        tester.widget<FaIcon>(heart()).color,
        EnclavdPalette.dark.textSecondary,
        reason: 'fresh unliked state adopted after refresh',
      );
    });
  });

  group('liked-by', () {
    testWidgets('"N Likes" shows when likes exist and opens the sheet', (
      tester,
    ) async {
      await pumpPost(tester, _post(likeCount: 3));

      expect(find.text('3 Likes'), findsOneWidget);

      await tester.tap(find.text('3 Likes'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('Dev'),
        findsWidgets,
        reason: 'likers sheet lists the liker',
      );
    });

    testWidgets('the count next to the heart is not a likers link', (
      tester,
    ) async {
      final social = await pumpPost(tester, _post(likeCount: 3));

      await tester.tap(find.text('3'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));

      expect(
        social.likerCalls,
        0,
        reason: 'the likers list lives behind "N Likes", not the count',
      );
      expect(
        find.text('Drag the heart onto the post to like it'),
        findsOneWidget,
        reason: 'the count is part of the like control, so a tap teaches the '
            'drag instead of opening a second likers list',
      );
      expect(
        social.toggleCalls,
        0,
        reason: 'tapping the count must not like the post',
      );
    });

    testWidgets(
      '"N Likes" sits INLINE opposite the buttons - same row, right '
      'side (site justify-between)',
      (tester) async {
        await pumpPost(tester, _post(likeCount: 3));

        final heartCenter = tester.getCenter(heart());
        final likedByCenter = tester.getCenter(find.text('3 Likes'));

        expect(
          (likedByCenter.dy - heartCenter.dy).abs() < 12,
          isTrue,
          reason: 'same vertical line as the like/comment buttons (inline, '
              'not a row below them)',
        );
        expect(
          likedByCenter.dx > heartCenter.dx + 100,
          isTrue,
          reason: 'on the OPPOSITE end of the row - buttons stay '
              'left-aligned, the likes label goes right',
        );
      },
    );

    testWidgets('"Likes" row hidden when there are no likes', (
      tester,
    ) async {
      await pumpPost(tester, _post());
      expect(find.textContaining('Likes'), findsNothing);
    });
  });

  // The expand hint is uniquely size 13 (FaIconData can't be compared to the
  // resolved IconData; the analyzer flags the ==).
  Finder expandHint() => find.byWidgetPredicate(
        (w) => w is FaIcon && w.size == 13 && w.color == Colors.white,
      );

  group('save image to device', () {
    testWidgets('long-press on the post image offers Save to device', (
      tester,
    ) async {
      await pumpPost(tester, _post(image: 'x.jpg'));

      expect(
        expandHint(),
        findsOneWidget,
        reason: 'post image (with the expand hint) is rendered',
      );

      await tester.longPress(expandHint());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('Save image to device'),
        findsOneWidget,
        reason: 'long-press opens the save sheet',
      );
      expect(
        find.textContaining('Enclavd folder'),
        findsOneWidget,
        reason: 'sheet explains where the image lands',
      );
    });

    testWidgets('posts without an image have no long-press save', (
      tester,
    ) async {
      await pumpPost(tester, _post());
      expect(expandHint(), findsNothing);
    });
  });

  group('youtube embeds', () {
    testWidgets('posts with a YouTube link show the embed card', (
      tester,
    ) async {
      // A 16:9 embed needs a phone-sized surface; the default viewport overflows.
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      await pumpPost(
        tester,
        _post(content: 'watch https://youtu.be/dQw4w9WgXcQ here'),
      );

      expect(
        find.byKey(const Key('youtube-play-button')),
        findsOneWidget,
        reason: 'resting play button on the embed card',
      );
      expect(
        find.byType(AspectRatio),
        findsOneWidget,
        reason: '16:9 embed frame',
      );
    });

    testWidgets('posts without a YouTube link have no embed card', (
      tester,
    ) async {
      await pumpPost(tester, _post());
      expect(find.byKey(const Key('youtube-play-button')), findsNothing);
    });
  });

  group('domain charted badge', () {
    Post domainPost() => Post.fromJson({
          'id': 7,
          'author_id': 2,
          'content': 'hello domain',
          'created_at': '2026-08-20 09:00:00',
          'feed_score': 1.5,
          'like_count': 0,
          'comment_count': 3,
          'user_liked': false,
          'warning_count': 0,
          'username': 'Dev',
          'profile_picture_url': '/a.png',
          'personality_type': null,
          'is_active': 'true',
          'rank': 'Member',
          'image': null,
          'is_owner': false,
          'has_domain': true,
          'domain_by': 42,
          'promoter_username': 'BigMod',
          'domain_name': 'Music',
          'domain_slug': 'music',
        });

    testWidgets('domain posts show the charted badge + See thread button', (
      tester,
    ) async {
      await pumpPost(tester, domainPost());

      expect(
        find.textContaining('charted this to', findRichText: true),
        findsOneWidget,
        reason: 'promotion banner text',
      );
      expect(
        find.textContaining('@BigMod', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('See thread'), findsOneWidget);
    });

    testWidgets('plain posts show neither the badge nor the thread button', (
      tester,
    ) async {
      await pumpPost(tester, _post());

      expect(
        find.textContaining('charted this to', findRichText: true),
        findsNothing,
      );
      expect(find.text('See thread'), findsNothing);
    });

    testWidgets('domain posts route the comment button to the forum thread', (
      tester,
    ) async {
      // _openDomainThread resolves AppServices lazily; with no container
      // it must not crash and must not open inline comments.
      await pumpPost(tester, domainPost());

      await tester.tap(findFa(FontAwesomeIcons.solidCommentDots));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('See thread'), findsOneWidget);
      // Inline comment composer never appears for domain posts.
      expect(find.byType(TextField), findsNothing);
    });
  });

  // The row's icons stay small; a square tap target around each control
  // (debug-painted neon green, see _TapZone) takes the hit instead, while the
  // empty row space stays inert.
  group('action tap zones', () {
    Finder commentIcon() => findFa(FontAwesomeIcons.solidCommentDots);
    Finder flameIcon() => findFa(FontAwesomeIcons.fire);

    testWidgets('the like square teaches the drag instead of liking', (
      tester,
    ) async {
      final social = await pumpPost(tester, _post());
      await tester.pump(); // publish the measured zones

      final heartCenter = tester.getCenter(heart());
      await tester.tapAt(Offset(heartCenter.dx, heartCenter.dy - 22));
      await tester.pump(const Duration(milliseconds: 400));

      expect(social.toggleCalls, 0);
      expect(
        find.text('Drag the heart onto the post to like it'),
        findsOneWidget,
        reason: 'the square runs the heart\'s gesture, not an instant like',
      );
      expect(find.text('0 Likes'), findsNothing);
    });

    testWidgets('holding the like square arms the drag', (tester) async {
      final social = await pumpPost(tester, _post());
      await tester.pump(); // publish the measured zones

      final heartCenter = tester.getCenter(heart());
      final squarePoint = Offset(heartCenter.dx, heartCenter.dy - 22);
      final gesture = await tester.startGesture(squarePoint);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Drag the heart here to like'), findsOneWidget);

      final body = tester.getCenter(find.text('hello world'));
      await gesture.moveTo(body);
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      // Drain the drop's burst animation before the test ends.
      await tester.pump(const Duration(milliseconds: 800));

      expect(social.toggleCalls, 1);
      expect(find.text('1 Likes'), findsOneWidget);
    });

    testWidgets('the like square unlikes a liked post', (tester) async {
      final social =
          await pumpPost(tester, _post(likeCount: 3, userLiked: true));
      social.respondLiked = false;
      social.respondCount = 2;
      await tester.pump();

      final heartCenter = tester.getCenter(heart());
      await tester.tapAt(Offset(heartCenter.dx, heartCenter.dy - 22));
      await tester.pump(const Duration(milliseconds: 400));

      expect(social.toggleCalls, 1);
      expect(find.text('2 Likes'), findsOneWidget);
    });

    testWidgets('the zone above the comment icon opens the comments', (
      tester,
    ) async {
      await pumpPost(tester, _post(commentCount: 3));
      await tester.pump();

      final iconCenter = tester.getCenter(commentIcon());
      await tester.tapAt(Offset(iconCenter.dx, iconCenter.dy - 22));
      // Let the double-tap window expire, then let the route build a frame.
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Comments'), findsOneWidget);
    });

    testWidgets('the zone above the flame ignites the post', (tester) async {
      final social = await pumpPost(tester, _post());
      await tester.pump();

      final flameCenter = tester.getCenter(flameIcon());
      await tester.tapAt(Offset(flameCenter.dx, flameCenter.dy - 22));
      // The tap resolves after the card's double-tap window.
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 200));

      expect(social.igniteCalls, 1);
    });

    testWidgets('empty row space does nothing', (tester) async {
      final social = await pumpPost(tester, _post(likeCount: 6));
      await tester.pump();

      final rowCenterY = tester.getCenter(commentIcon()).dy;
      await tester.tapAt(Offset(300, rowCenterY));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      expect(social.toggleCalls, 0, reason: 'no band may reach the whitespace');
      expect(social.igniteCalls, 0);
      expect(find.text('Comments'), findsNothing);
      expect(
          find.text('Drag the heart onto the post to like it'), findsNothing);
    });
  });

  group('drag to like', () {
    testWidgets(
        'holding the heart shows the tray and dropping on the body '
        'likes the post', (tester) async {
      final social = await pumpPost(tester, _post());

      final gesture = await tester.startGesture(tester.getCenter(heart()));
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.text('Drag the heart here to like'),
        findsOneWidget,
        reason: 'the hold arms the drop tray',
      );

      await gesture.moveTo(tester.getCenter(find.text('hello world')));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));
      // The tray fades out, then removes itself on the next frame.
      await tester.pump();

      expect(social.toggleCalls, 1, reason: 'the drop creates a like');
      expect(find.text('1 Likes'), findsOneWidget);
      expect(find.text('Drag the heart here to like'), findsNothing);
    });

    testWidgets('dropping outside the body cancels', (tester) async {
      final social = await pumpPost(tester, _post());

      final gesture = await tester.startGesture(tester.getCenter(heart()));
      await tester.pump(const Duration(milliseconds: 400));
      // The author row sits above the drop tray, so this is a cancel.
      await gesture.moveTo(tester.getCenter(find.text('Dev')));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 800));

      expect(social.toggleCalls, 0);
      expect(find.textContaining('Likes'), findsNothing);
    });

    testWidgets('the tray appears almost immediately on press', (tester) async {
      final social = await pumpPost(tester, _post());

      final gesture = await tester.startGesture(tester.getCenter(heart()));
      await tester.pump(const Duration(milliseconds: 40));
      expect(find.text('Drag the heart here to like'), findsNothing);

      await tester.pump(const Duration(milliseconds: 60));
      expect(
        find.text('Drag the heart here to like'),
        findsOneWidget,
        reason: 'the tray appears within a few frames of the press',
      );

      await gesture.up();
      await tester.pump(const Duration(milliseconds: 400));
      // Releasing early is a plain tap: it teaches the drag instead of liking.
      expect(social.toggleCalls, 0);
      expect(
        find.text('Drag the heart onto the post to like it'),
        findsOneWidget,
      );
    });

    testWidgets('a tap on a moving feed stops it without liking', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final social = _FakeSocial();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildEnclavdTheme(),
          home: Scaffold(
            body: ListView(
              children: [
                const SizedBox(height: 60),
                PostCard(
                  post: _post(),
                  apiBaseUrl: 'https://example.com',
                  social: social,
                ),
                const SizedBox(height: 2400),
              ],
            ),
          ),
        ),
      );

      await tester.fling(find.text('hello world'), const Offset(0, -150), 2500);
      await tester.pump();

      final position =
          tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      expect(position.isScrollingNotifier.value, isTrue);
      // The card only shifts a little, so the heart is still on screen and
      // the tap really lands on it mid-fling.
      expect(tester.getCenter(heart()).dy, greaterThan(20));

      await tester.tap(heart(), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 16));
      expect(position.isScrollingNotifier.value, isFalse);
      final haltedAt = position.pixels;
      await tester.pump(const Duration(milliseconds: 500));

      expect(position.pixels, haltedAt, reason: 'the tap halts the fling');
      expect(
        social.toggleCalls,
        0,
        reason: 'a tap that stops a scroll must not like the post',
      );
    });

    testWidgets('a quick swipe that starts on the heart never arms the drag', (
      tester,
    ) async {
      final social = await pumpPost(tester, _post());

      final gesture = await tester.startGesture(tester.getCenter(heart()));
      // A real flick has already moved past the slop radius within a frame
      // or two, long before the hold window resolves.
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.moveBy(const Offset(0, -60));
      await tester.pump(const Duration(milliseconds: 400));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 800));

      expect(find.text('Drag the heart here to like'), findsNothing);
      expect(social.toggleCalls, 0);
    });
  });
}

/// FaIcon stores FaIconData as plain IconData; finders must compare code points (11.x quirk).
Finder findFa(FaIconData icon) => find.byWidgetPredicate(
      (w) =>
          w is FaIcon && w.icon != null && w.icon!.codePoint == icon.codePoint,
    );
