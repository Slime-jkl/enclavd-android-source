import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:enclavd/api/api_client.dart';
import 'package:enclavd/api/feed_service.dart';
import 'package:enclavd/api/social_service.dart';
import 'package:enclavd/screens/comments_screen.dart';
import 'package:enclavd/services/sound_service.dart';
import 'package:enclavd/theme/enclavd_theme.dart';
import 'package:enclavd/widgets/enclavd_avatar.dart';
import 'package:enclavd/widgets/post_card.dart';
import 'package:enclavd/widgets/thread_connector.dart';

class _NoopStore implements SessionStore {
  @override
  Future<void> clear() async {}

  @override
  Future<List<SessionCookie>> load() async => const [];

  @override
  Future<void> save(List<SessionCookie> cookies) async {}
}

class _FakeSocial extends SocialService {
  _FakeSocial({this.comments = const []})
      : super(
            ApiClient(store: _NoopStore(), apiBaseUrl: 'https://example.com'));

  final List<Comment> comments;
  final List<String> sent = [];
  final List<int?> sentParents = [];
  final List<int> likedComments = [];

  @override
  Future<CommentPage> listComments(int postId,
      {bool asc = false,
      int limit = SocialService.pageSize,
      int offset = 0}) async {
    return CommentPage(
      comments: offset == 0 ? comments : const [],
      total: comments.length,
      hasMore: false,
    );
  }

  @override
  Future<(Comment, int)> createComment(int postId, String content,
      {int? parentCommentId}) async {
    sent.add(content);
    sentParents.add(parentCommentId);
    return (
      Comment(
        id: 999,
        postId: postId,
        userId: 1,
        username: 'Me',
        profilePictureUrl: '/public/avatars/me.png',
        personalityType: null,
        nameColor: 'text-gray-400',
        hasWarnings: false,
        createdAt: 'now',
        content: content,
        isOwner: true,
        parentCommentId: parentCommentId,
      ),
      3,
    );
  }

  @override
  Future<LikeResult> toggleCommentLike(int commentId) async {
    likedComments.add(commentId);
    return const LikeResult(action: 'liked', likeCount: 1);
  }

  @override
  Future<int> deleteComment(int commentId, int postId) async => 0;

  /// (comment id, new body) pairs the screen asked the server to store.
  final List<(int, String)> edits = [];

  @override
  Future<void> updateComment(int commentId, String content,
      {String originalContent = ''}) async {
    edits.add((commentId, content));
  }
}

Map<String, dynamic> _postJson() => {
      'id': 218,
      'author_id': 1,
      'content': 'The post content',
      'created_at': '2026-08-12 10:32:59',
      'feed_score': null,
      'like_count': 1,
      'comment_count': 2,
      'user_liked': false,
      'warning_count': 0,
      'username': 'Developer',
      'profile_picture_url': '/public/avatars/dev.png',
      'personality_type': 'INTJ',
      'is_active': 'true',
      'rank': 'SysOp',
      'image': null,
      'is_owner': false,
      'has_domain': false,
    };

Post _post() => Post.fromJson(_postJson());

/// The row tint the highlight paints (site: bg-blue-500/10).
Finder _highlightTint() => find.byWidgetPredicate((w) =>
    w is Container &&
    w.decoration is BoxDecoration &&
    (w.decoration! as BoxDecoration).color == const Color(0x1A3B82F6));

Comment _comment(int id, String text,
        {int? parent,
        bool own = false,
        String username = '',
        String nameColor = 'text-gray-400'}) =>
    Comment(
      id: id,
      postId: 218,
      userId: own ? 1 : 2,
      username: username.isNotEmpty ? username : (own ? 'Me' : 'Someone'),
      profilePictureUrl: '/public/avatars/x.png',
      personalityType: null,
      nameColor: nameColor,
      hasWarnings: false,
      createdAt: '5m',
      content: text,
      isOwner: own,
      parentCommentId: parent,
    );

/// Tap the visible [action] button ('reply' | 'edit' | 'delete') on the
/// comment row [commentId]. Returns once whatever it opened has settled.
Future<void> pickAction(
    WidgetTester tester, int commentId, String action) async {
  final button = find.byKey(Key('comment-$action-$commentId'));
  await tester.ensureVisible(button);
  await tester.pump(const Duration(milliseconds: 50));
  await tester.tap(button);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SoundService.muted = true);
  tearDown(() => SoundService.muted = false);

  Widget wrap(Widget child) => MaterialApp(
        theme: buildEnclavdTheme(),
        home: child,
      );

  testWidgets('a comment heart toggles its like through the API',
      (tester) async {
    final social = _FakeSocial(comments: [_comment(1, 'Root comment')]);
    await tester.pumpWidget(wrap(CommentsScreen(
      postId: _post().id,
      initialCount: _post().commentCount,
      social: social,
      apiBaseUrl: 'https://example.com',
    )));
    await tester.pump(const Duration(milliseconds: 50));

    final heart = find.byKey(const Key('comment-like-1'));
    expect(heart, findsOneWidget);
    expect(
        find.descendant(of: heart, matching: find.text('0')), findsOneWidget);

    await tester.tap(heart);
    await tester.pump(const Duration(milliseconds: 50));

    expect(social.likedComments, [1]);
    expect(
        find.descendant(of: heart, matching: find.text('1')), findsOneWidget);
  });

  testWidgets('nested replies start collapsed behind the count toggle',
      (tester) async {
    final social = _FakeSocial(comments: [
      _comment(1, 'Root comment'),
      _comment(2, 'Child reply', parent: 1),
    ]);
    await tester.pumpWidget(wrap(CommentsScreen(
      postId: _post().id,
      initialCount: _post().commentCount,
      social: social,
      apiBaseUrl: 'https://example.com',
    )));
    await tester.pump(const Duration(milliseconds: 50));

    // The thread + the pinned composer; no post preview above them.
    expect(find.text('The post content'), findsNothing);
    expect(find.text('Root comment'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    // The nested reply is hidden behind its count toggle by default.
    expect(find.text('Child reply'), findsNothing);
    expect(find.text('1 reply'), findsOneWidget);
    expect(find.text('Replying to @Someone'), findsNothing);

    // Tapping the toggle expands the reply under the root.
    await tester.tap(find.text('1 reply'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Child reply'), findsOneWidget);
    expect(find.text('Replying to @Someone'), findsOneWidget);

    // Tapping again collapses it back behind the toggle.
    await tester.tap(find.text('Hide reply'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Child reply'), findsNothing);
    expect(find.text('1 reply'), findsOneWidget);
  });

  testWidgets('the comment a notification landed on is revealed and tinted',
      (tester) async {
    final social = _FakeSocial(comments: [
      _comment(1, 'Root comment'),
      _comment(2, 'Child reply', parent: 1),
      _comment(3, 'Another root'),
    ]);
    await tester.pumpWidget(wrap(CommentsScreen(
      postId: _post().id,
      initialCount: _post().commentCount,
      social: social,
      apiBaseUrl: 'https://example.com',
      highlightCommentId: 2,
    )));
    await tester.pump(const Duration(milliseconds: 50));

    // A nested reply: its group opens itself so the row is on screen.
    expect(find.text('Child reply'), findsOneWidget);
    expect(find.text('Replying to @Someone'), findsOneWidget);
    // Exactly one row wears the tint, and it is the target's.
    expect(_highlightTint(), findsOneWidget);
  });

  testWidgets('nothing is tinted without a target', (tester) async {
    final social = _FakeSocial(comments: [_comment(1, 'Root comment')]);
    await tester.pumpWidget(wrap(CommentsScreen(
      postId: _post().id,
      initialCount: _post().commentCount,
      social: social,
      apiBaseUrl: 'https://example.com',
    )));
    await tester.pump(const Duration(milliseconds: 50));

    expect(_highlightTint(), findsNothing);
  });

  testWidgets('the post heads the thread, above the comments', (tester) async {
    final social = _FakeSocial(comments: [_comment(1, 'Root comment')]);
    final post = _post();
    await tester.pumpWidget(wrap(CommentsScreen(
      postId: post.id,
      initialCount: post.commentCount,
      social: social,
      apiBaseUrl: 'https://example.com',
      post: post,
    )));
    await tester.pump(const Duration(milliseconds: 50));

    // Author + body of the post, then the thread under it.
    expect(find.byType(PostAuthorRow), findsOneWidget);
    expect(find.byType(PostContent), findsOneWidget);
    expect(find.text('The post content'), findsOneWidget);
    expect(find.text('Root comment'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('The post content')).dy <
          tester.getTopLeft(find.text('Root comment')).dy,
      isTrue,
      reason: 'the post sits above the comments',
    );
  });

  testWidgets('the post header carries its carousel', (tester) async {
    final social = _FakeSocial(comments: [_comment(1, 'Root comment')]);
    final post = Post.fromJson(_postJson()
      ..['image'] = '/public/gallery/a.jpg'
      ..['images'] = ['/public/gallery/a.jpg', '/public/gallery/b.jpg']);
    await tester.pumpWidget(wrap(CommentsScreen(
      postId: post.id,
      initialCount: post.commentCount,
      social: social,
      apiBaseUrl: 'https://example.com',
      post: post,
    )));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(PostCarousel), findsOneWidget);
  });

  testWidgets('a long post collapses but never hides the composer',
      (tester) async {
    final social = _FakeSocial(comments: [_comment(1, 'Root comment')]);
    final post = Post.fromJson(_postJson()..['content'] = 'word ' * 200);
    await tester.pumpWidget(wrap(CommentsScreen(
      postId: post.id,
      initialCount: post.commentCount,
      social: social,
      apiBaseUrl: 'https://example.com',
      post: post,
    )));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Root comment'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget); // composer still there
    // 4-line clamp with the toggle, so a long body cannot bury the thread.
    expect(find.text('Show more'), findsOneWidget);
  });

  testWidgets('deleting an own comment asks first, then drops the subtree',
      (tester) async {
    final social = _FakeSocial(comments: [
      _comment(1, 'My comment', own: true),
      _comment(2, 'Child reply', parent: 1),
    ]);
    await tester.pumpWidget(wrap(CommentsScreen(
      postId: _post().id,
      initialCount: _post().commentCount,
      social: social,
      apiBaseUrl: 'https://example.com',
    )));
    await tester.pump(const Duration(milliseconds: 50));

    // Delete lives behind a long press on your own comment: the list blurs
    // away and only that comment stays legible with the destructive action.
    await tester.longPress(find.text('My comment'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('My comment'), findsNWidgets(2));
    expect(find.text('Delete'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.text('My comment'), findsOneWidget);
    expect(find.text('1 reply'), findsOneWidget);

    // Confirming removes the comment and its replies together.
    await tester.longPress(find.text('My comment'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Delete'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.text('My comment'), findsNothing);
    expect(find.text('1 reply'), findsNothing);
  });

  testWidgets('an own comment offers Reply first, Edit second, no Delete',
      (tester) async {
    final social =
        _FakeSocial(comments: [_comment(1, 'My comment', own: true)]);
    await tester.pumpWidget(wrap(CommentsScreen(
      postId: _post().id,
      initialCount: _post().commentCount,
      social: social,
      apiBaseUrl: 'https://example.com',
    )));
    await tester.pump(const Duration(milliseconds: 50));

    final reply = find.byKey(const Key('comment-reply-1'));
    final edit = find.byKey(const Key('comment-edit-1'));
    expect(reply, findsOneWidget);
    expect(edit, findsOneWidget);
    expect(find.byKey(const Key('comment-delete-1')), findsNothing);
    expect(tester.getCenter(reply).dx < tester.getCenter(edit).dx, isTrue,
        reason: 'Reply comes before Edit');
  });

  testWidgets('an own comment can be edited in place', (tester) async {
    final social = _FakeSocial(comments: [_comment(1, 'My typo', own: true)]);
    await tester.pumpWidget(wrap(CommentsScreen(
      postId: _post().id,
      initialCount: _post().commentCount,
      social: social,
      apiBaseUrl: 'https://example.com',
    )));
    await tester.pump(const Duration(milliseconds: 50));

    await pickAction(tester, 1, 'edit');
    await tester.pump(const Duration(milliseconds: 300));

    // The sheet opens on the stored text, cursor at the end.
    final field =
        tester.widget<TextField>(find.byKey(const Key('commentEditorField')));
    expect(field.controller!.text, 'My typo');

    await tester.enterText(
        find.byKey(const Key('commentEditorField')), 'My fixed text');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(social.edits, [(1, 'My fixed text')]);
    // The row repainted from the new body (the span cache is keyed to it).
    expect(find.text('My fixed text'), findsOneWidget);
    expect(find.text('My typo'), findsNothing);
  });

  testWidgets('nested avatar stays top-aligned so the L hits its center',
      (tester) async {
    // A multi-line reply makes the row tall; the avatar must hug the top
    // (elbowY 20 = 6 pad + 28/2) instead of floating mid-row.
    final long = 'word ' * 40;
    final social = _FakeSocial(comments: [
      _comment(1, 'Root comment'),
      _comment(2, long, parent: 1),
    ]);
    await tester.pumpWidget(wrap(CommentsScreen(
      postId: _post().id,
      initialCount: _post().commentCount,
      social: social,
      apiBaseUrl: 'https://example.com',
    )));
    await tester.pump(const Duration(milliseconds: 50));

    // The group starts collapsed; open it so the elbow row exists.
    await tester.tap(find.text('1 reply'));
    await tester.pump(const Duration(milliseconds: 50));

    final elbowBox = tester.renderObject<RenderBox>(find.byType(ThreadElbow));
    expect(elbowBox.size.height, greaterThan(100),
        reason: 'multi-line reply must make the row tall');

    // The child avatar is the second x.png one (root first, child after).
    final childAvatar = find.byWidgetPredicate(
        (w) => w is EnclavdAvatar && w.url.contains('x.png') && w.size == 28);
    final avatarBox = tester.renderObject<RenderBox>(childAvatar.last);
    final rowTop = elbowBox.localToGlobal(Offset.zero).dy;
    final avatarTop = avatarBox.localToGlobal(Offset.zero).dy;
    final avatarCenter =
        avatarBox.localToGlobal(Offset(0, avatarBox.size.height / 2)).dy;

    expect(avatarBox.size.height, 28);
    expect(avatarTop - rowTop, closeTo(6, 1), reason: 'avatar top pad');
    expect(avatarCenter - rowTop, closeTo(20, 1),
        reason: 'avatar center must sit on the elbow arm (6 + 28/2)');
    expect(avatarCenter - rowTop, lessThan(elbowBox.size.height / 3),
        reason: 'avatar must NOT be vertically centered on tall rows');

    // The rail hangs from the ROOT avatar's middle with air, not glued
    // to its rim: bridge x = the avatar center (14), start a gap below
    // the circle bottom (6 pad + 28 box + 4), and the first child rail
    // picks up at the same x flush below the root row.
    final rail = tester.widget<RailDrop>(find.byType(RailDrop));
    final railBox = tester.renderObject<RenderBox>(find.byType(RailDrop));
    expect(rail.railX, 14, reason: 'bridge drops under the avatar center');
    expect(rail.startY, 38,
        reason: 'bridge starts a gap below the avatar bottom (34 + 4)');
    final rootAvatarBox = tester.renderObject<RenderBox>(childAvatar.first);
    final rootTop = rootAvatarBox.localToGlobal(Offset.zero).dy;
    final railStart = railBox.localToGlobal(Offset(0, rail.startY)).dy;
    expect(railStart, greaterThan(rootTop + 28),
        reason: 'bridge must clear the avatar, not touch its rim');
    expect(railStart, closeTo(rootTop + 32, 1),
        reason: 'about 4px of air between the avatar bottom and the stem');
    final railX = railBox.localToGlobal(Offset(rail.railX, 0)).dx;
    expect(
        railX,
        closeTo(
            rootAvatarBox
                .localToGlobal(Offset(rootAvatarBox.size.width / 2, 0))
                .dx,
            0.5),
        reason: 'stem passes through the avatar middle, not beside it');
    final elbowX =
        elbowBox.localToGlobal(Offset(elbowBox.size.width / 2, 0)).dx;
    expect(elbowX, closeTo(railX, 0.5),
        reason: 'child rail continues the bridge at the same x');
    expect(railBox.localToGlobal(Offset(0, railBox.size.height)).dy,
        closeTo(rowTop, 0.5),
        reason: 'bridge bottom must be flush with the first elbow');
  });

  testWidgets('sending arms the parent id and prepends the new comment',
      (tester) async {
    final social = _FakeSocial(comments: [_comment(1, 'Root comment')]);
    await tester.pumpWidget(wrap(CommentsScreen(
      postId: _post().id,
      initialCount: _post().commentCount,
      social: social,
      apiBaseUrl: 'https://example.com',
    )));
    await tester.pump(const Duration(milliseconds: 50));

    // Reply to the root: the chip appears above the composer.
    await pickAction(tester, 1, 'reply');
    expect(find.text('Replying to @Someone'), findsOneWidget); // chip

    // The mention prefill stays in the field; type after it (enterText
    // would REPLACE the whole text).
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, '@Someone ');
    field.controller!.text = '${field.controller!.text}My comment';
    await tester.tap(find.byTooltip('Send comment'));
    await tester.pump(const Duration(milliseconds: 50));

    expect(social.sent, ['@Someone My comment']);
    expect(social.sentParents, [1]);
    // The new reply nests under the root, so it starts behind the
    // count toggle; the chip is cleared too.
    expect(find.text('1 reply'), findsOneWidget);
    expect(find.textContaining('My comment'), findsNothing);
    expect(find.text('Replying to @Someone'), findsNothing);

    // Expanding shows the plain (non-quoted) reply under the root with
    // its reply-to hint.
    await tester.tap(find.text('1 reply'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('My comment'), findsOneWidget);
    expect(find.text('Replying to @Someone'), findsOneWidget);
  });

  testWidgets('a tap inside the cooldown cannot post the comment twice',
      (tester) async {
    final social = _FakeSocial(comments: const []);
    await tester.pumpWidget(wrap(CommentsScreen(
      postId: _post().id,
      initialCount: 0,
      social: social,
      apiBaseUrl: 'https://example.com',
    )));
    await tester.pump(const Duration(milliseconds: 50));

    await tester.enterText(find.byType(TextField), 'Agreed!');
    await tester.pump();
    await tester.tap(find.byTooltip('Send comment'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(social.sent, ['Agreed!']);

    // Locked for the cooldown, text back in the box: the spam tap is
    // refused (site: comments.js holds the button for 5s).
    final sendBtn = tester.widget<InkWell>(find
        .descendant(
          of: find.byTooltip('Send comment'),
          matching: find.byType(InkWell),
        )
        .first);
    expect(sendBtn.onTap, isNull, reason: 'locked while cooling down');

    await tester.enterText(find.byType(TextField), 'Agreed!');
    await tester.pump();
    await tester.tap(find.byTooltip('Send comment'), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 50));
    expect(social.sent, ['Agreed!'], reason: 'no second comment');

    await tester.pump(const Duration(seconds: 5));
    await tester.enterText(find.byType(TextField), 'Second');
    await tester.pump();
    await tester.tap(find.byTooltip('Send comment'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(social.sent, ['Agreed!', 'Second']);
  });

  testWidgets('an empty thread offers a write-a-comment action',
      (tester) async {
    final social = _FakeSocial(comments: const []);
    await tester.pumpWidget(wrap(CommentsScreen(
      postId: _post().id,
      initialCount: 0,
      social: social,
      apiBaseUrl: 'https://example.com',
    )));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('No comments yet'), findsOneWidget);
    expect(find.text('Be the first to reply to this post.'), findsOneWidget);

    await tester.tap(find.text('Write a comment'));
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.focusNode?.hasFocus, isTrue,
        reason: 'the empty-state action arms the composer');
  });

  testWidgets('back button closes the screen and returns the count',
      (tester) async {
    final social = _FakeSocial(comments: [_comment(1, 'Root comment')]);
    int? popped;
    await tester.pumpWidget(MaterialApp(
      theme: buildEnclavdTheme(),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async {
                popped = await Navigator.of(context).push<int>(
                  CommentsScreen.route(
                    postId: _post().id,
                    initialCount: _post().commentCount,
                    social: social,
                    apiBaseUrl: 'https://example.com',
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    // Zoom route (340ms) + the async comment load; fixed pumps, no
    // pumpAndSettle (network-image shimmers never settle in tests).
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(CommentsScreen), findsOneWidget);

    await tester.tap(find.byTooltip('Close'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(CommentsScreen), findsNothing);
    expect(popped, 1); // the loaded total (1 comment)
  });

  testWidgets('post card comment tap opens the full-screen comments',
      (tester) async {
    final social = _FakeSocial(comments: [_comment(1, 'Root comment')]);
    await tester.pumpWidget(wrap(Scaffold(
      body: PostCard(
        post: _post(),
        apiBaseUrl: 'https://example.com',
        social: social,
      ),
    )));

    await tester.tap(findFa(FontAwesomeIcons.solidCommentDots).first);
    // Double-tap detector delays the tap ~300ms, then the zoom route.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(CommentsScreen), findsOneWidget);
    expect(find.text('Root comment'), findsOneWidget);
  });

  testWidgets('a banned author name is struck through', (tester) async {
    final social = _FakeSocial(comments: [
      _comment(1, 'Banned comment',
          username: 'Banned',
          nameColor: 'text-neutral-500 line-through hover:text-neutral-400'),
    ]);
    await tester.pumpWidget(wrap(CommentsScreen(
      postId: _post().id,
      initialCount: _post().commentCount,
      social: social,
      apiBaseUrl: 'https://example.com',
    )));
    await tester.pump(const Duration(milliseconds: 50));

    final name = tester.widget<Text>(find.text('Banned'));
    expect(name.style!.decoration, TextDecoration.lineThrough);
    expect(name.style!.color, EnclavdPalette.dark.rankName('Blocked'));
  });
}

/// FaIcon stores FaIconData as plain IconData; finders must compare code points (11.x quirk).
Finder findFa(FaIconData icon) => find.byWidgetPredicate((w) =>
    w is FaIcon && w.icon != null && w.icon!.codePoint == icon.codePoint);
