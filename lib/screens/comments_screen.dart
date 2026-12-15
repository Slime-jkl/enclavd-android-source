import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/material.dart';

import '../api/api_client.dart'; // friendlyErrorText
import '../api/feed_service.dart'; // Post
import '../api/social_service.dart';
import '../services/analytics_service.dart';
import '../main.dart';
import '../theme/enclavd_theme.dart';
import '../widgets/ui/desktop_frame.dart';
import '../utils/content_spans.dart';
import '../utils/submit_lock.dart';
import '../widgets/comment_editor_sheet.dart';
import '../widgets/comment_section.dart';
import '../widgets/post_card.dart'
    show PostAuthorRow, PostContent, PostCarousel;
import '../widgets/shimmer.dart';
import '../widgets/ui/app_button.dart';
import '../widgets/ui/app_empty_state.dart';

/// Full-screen comments for a post with the composer pinned at the bottom.
/// The post itself heads the list (author, body, image/carousel) so the
/// thread reads in context; it scrolls away, it is not pinned. Pops with
/// the latest comment count so the feed card stays in sync.
class CommentsScreen extends StatefulWidget {
  const CommentsScreen({
    super.key,
    required this.postId,
    this.initialCount = 0,
    required this.social,
    required this.apiBaseUrl,
    this.highlightCommentId,
    this.post,
  });

  final int postId;

  /// The count the caller already knows (a feed card); the first page
  /// corrects it.
  final int initialCount;

  final SocialService social;
  final String apiBaseUrl;

  /// Comment to land on - a notification tap: the list pages forward until
  /// it is loaded, then scrolls to it and tints it.
  final int? highlightCommentId;

  /// The post the comments belong to. A feed card already holds it; the
  /// notification path passes null and the screen fetches it.
  final Post? post;

  /// Zoom-in route: the page scales + fades in from the card, and
  /// reverses (zoom-out) when the back button closes it.
  static Route<int> route({
    required int postId,
    int initialCount = 0,
    required SocialService social,
    required String apiBaseUrl,
    int? highlightCommentId,
    Post? post,
  }) {
    return PageRouteBuilder<int>(
      transitionDuration: const Duration(milliseconds: 340),
      reverseTransitionDuration: const Duration(milliseconds: 280),
      pageBuilder: (_, __, ___) => CommentsScreen(
        postId: postId,
        initialCount: initialCount,
        social: social,
        apiBaseUrl: apiBaseUrl,
        highlightCommentId: highlightCommentId,
        post: post,
      ),
      transitionsBuilder: (_, animation, __, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.92, end: 1).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  @override
  State<CommentsScreen> createState() => _CommentsScreenState();
}

class _CommentsScreenState extends State<CommentsScreen> {
  // Owned here so reply taps can insert "@username " and focus the
  // pinned composer.
  final _commentController = TextEditingController();
  final _commentFocus = FocusNode();
  // One comment at a time plus a cooldown (site: comments.js locks the
  // submit button for 5s), so a spam tap cannot double-post.
  final _commentLock = SubmitLock();

  // Set by a comment's reply button: arms parent_comment_id on submit
  // and shows the "Replying to @user" chip above the composer.
  Comment? _replyTarget;

  List<Comment> _comments = const [];
  bool _commentsLoading = true;
  String? _commentsError;

  bool _commentsHasMore = false;
  bool _commentsLoadingMore = false;

  int _commentCount = 0;

  /// Comment ids with a like request in flight. A second tap is ignored
  /// rather than racing the first toggle.
  final Set<int> _likeBusy = {};

  /// Header post: handed in by the feed card, fetched on the notification
  /// path where only the id is known.
  Post? _post;
  bool _postLoading = false;

  /// How many extra pages the highlight seek may pull before giving up: a
  /// stale target (deleted comment) must not page through the whole thread.
  static const int _highlightMaxPages = 6;

  @override
  void initState() {
    super.initState();
    _commentCount = widget.initialCount;
    _post = widget.post;
    _loadComments();
    if (_post == null) _loadPost();
  }

  Future<void> _loadPost() async {
    setState(() => _postLoading = true);
    try {
      final services = AppServices.current ?? await AppServices.create();
      final post = await services.feed.fetchPost(widget.postId);
      if (!mounted) return;
      setState(() {
        _post = post;
        _postLoading = false;
      });
    } catch (_) {
      // The thread still works without the header.
      if (!mounted) return;
      setState(() => _postLoading = false);
    }
  }

  @override
  void dispose() {
    _commentController.dispose();
    _commentFocus.dispose();
    _commentLock.dispose();
    super.dispose();
  }

  Future<void> _loadComments() async {
    setState(() {
      _commentsLoading = true;
      _commentsError = null;
    });
    try {
      // page 1, DESC
      final page = await widget.social.listComments(widget.postId);
      if (!mounted) return;
      setState(() {
        _comments = page.comments;
        _commentCount = page.total;
        _commentsHasMore = page.hasMore;
        _commentsLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _commentsLoading = false;
        _commentsError = 'Could not load comments.';
      });
      return;
    }
    // Outside the fetch's try: a seek that comes up empty must not blank a
    // list that loaded fine.
    await _seekHighlight();
  }

  /// Pages forward until the comment a notification pointed at is loaded
  /// (it is usually in the first page; a busy post can push it back), so
  /// the list can scroll to it.
  Future<void> _seekHighlight() async {
    final target = widget.highlightCommentId;
    if (target == null) return;
    var pages = 0;
    while (mounted &&
        pages < _highlightMaxPages &&
        _commentsHasMore &&
        !_comments.any((c) => c.id == target)) {
      pages++;
      final before = _comments.length;
      await _loadMoreComments();
      // A failed or empty page must not spin this loop.
      if (_comments.length == before) return;
    }
  }

  Future<void> _loadMoreComments() async {
    if (_commentsLoadingMore || !_commentsHasMore) return;
    setState(() => _commentsLoadingMore = true);
    try {
      final page = await widget.social.listComments(
        widget.postId,
        offset: _comments.length,
      );
      if (!mounted) return;
      setState(() {
        _comments = [..._comments, ...page.comments];
        _commentCount = page.total;
        _commentsHasMore = page.hasMore;
        _commentsLoadingMore = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _commentsLoadingMore = false);
      _toast('Could not load more comments.');
    }
  }

  void _replyToComment(Comment comment) {
    final current = _commentController.text.trim();
    final mention = '@${comment.username} ';
    _commentController.text = current.isEmpty ? mention : '$current $mention';
    _commentController.selection =
        TextSelection.collapsed(offset: _commentController.text.length);
    setState(() => _replyTarget = comment);
    _commentFocus.requestFocus();
  }

  void _dismissReplyTarget() => setState(() => _replyTarget = null);

  Future<void> _sendComment() async {
    final content = _commentController.text.trim();
    if (content.isEmpty || !_commentLock.begin()) return;
    final isReply = _replyTarget != null;
    setState(() {
      // Optimistic: bump now, server total corrects on success.
      _commentCount += 1;
    });
    try {
      final (comment, newCount) = await widget.social.createComment(
        widget.postId,
        content,
        parentCommentId: _replyTarget?.id,
      );
      trackEvent('comment_created', props: {
        'post_id': widget.postId,
        'is_reply': isReply,
      });
      if (!mounted) return;
      setState(() {
        // Newest first (server order). A retried send answers with the
        // row it already stored: same id, so it stays one comment.
        if (!_comments.any((c) => c.id == comment.id)) {
          _comments = [comment, ..._comments];
        }
        _commentCount = newCount;
        _replyTarget = null;
      });
      _commentController.clear();
      _commentFocus.unfocus();
    } catch (e) {
      if (!mounted) return;
      setState(() => _commentCount -= 1); // roll back the optimistic bump
      _toast(friendlyErrorText(e));
    } finally {
      // Cooldown on the way out of every attempt.
      _commentLock.end(_onCommentLockFree);
    }
  }

  void _onCommentLockFree() {
    if (mounted) setState(() {});
  }

  /// Drops a comment and its whole subtree from the local list (the
  /// server deletes the subtree too).
  void _dropCommentSubtree(int id) {
    final toDrop = <int>{id};
    var grew = true;
    while (grew) {
      grew = false;
      for (final c in _comments) {
        if (c.parentCommentId != null &&
            toDrop.contains(c.parentCommentId) &&
            !toDrop.contains(c.id)) {
          toDrop.add(c.id);
          grew = true;
        }
      }
    }
    _comments = _comments.where((c) => !toDrop.contains(c.id)).toList();
  }

  void _replaceComment(int id, Comment next) {
    _comments = [
      for (final c in _comments) c.id == id ? next : c,
    ];
  }

  /// Optimistic like: the heart flips now, the server's absolute count
  /// reconciles it (and rolls back) when the request lands.
  Future<void> _toggleCommentLike(Comment comment) async {
    if (!_likeBusy.add(comment.id)) return;
    final liked = !comment.userLiked;
    final count = liked
        ? comment.likeCount + 1
        : (comment.likeCount > 0 ? comment.likeCount - 1 : 0);
    setState(() => _replaceComment(comment.id, comment.withLike(count, liked)));
    try {
      final result = await widget.social.toggleCommentLike(comment.id);
      if (!mounted) return;
      final current = _comments.firstWhere(
        (c) => c.id == comment.id,
        orElse: () => comment,
      );
      setState(() => _replaceComment(
          comment.id, current.withLike(result.likeCount, result.liked)));
    } catch (_) {
      if (!mounted) return;
      setState(() => _replaceComment(comment.id, comment));
      _toast('Could not update the like.');
    } finally {
      _likeBusy.remove(comment.id);
    }
  }

  Future<void> _deleteComment(Comment comment) async {
    setState(() {
      _dropCommentSubtree(comment.id);
      _commentCount -= 1; // optimistic; server total corrects on success
    });
    try {
      final newCount =
          await widget.social.deleteComment(comment.id, widget.postId);
      if (!mounted) return;
      setState(() => _commentCount = newCount);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _commentCount += 1; // roll back
        // Restore the comment (newest-first by id, like the server order).
        _comments = [..._comments, comment]
          ..sort((a, b) => b.id.compareTo(a.id));
      });
      _toast('Could not delete the comment.');
    }
  }

  /// Opens the edit sheet on your own comment. The sheet keeps the typed
  /// text if the server rejects it (a mention you are not allowed to add,
  /// for instance), so the failure is recoverable in place.
  Future<void> _editComment(Comment comment) async {
    final saved = await showCommentEditor(
      context,
      title: 'Edit comment',
      // The quote above a reply is built from its target, never stored, so
      // only the body goes in the field.
      initialText: parseCommentQuote(comment.content)?.body ?? comment.content,
      onSubmit: (text) => widget.social.updateComment(
        comment.id,
        text,
        originalContent: comment.content,
      ),
    );
    if (saved == null || !mounted) return;
    setState(() {
      _comments = [
        for (final c in _comments)
          c.id == comment.id ? c.withContent(saved) : c,
      ];
    });
    _toast('Comment updated');
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _close() => Navigator.of(context).pop(_commentCount);

  /// The post heading the thread: author row, body, then its image or
  /// carousel. Part of the scroll, so a long post never pins the list.
  List<Widget> _header(Post post) => [
        PostAuthorRow(post: post, apiBaseUrl: widget.apiBaseUrl),
        const SizedBox(height: 10),
        PostContent(post: post),
        if (post.galleryImages.isNotEmpty) ...[
          const SizedBox(height: 8),
          PostCarousel(post: post, apiBaseUrl: widget.apiBaseUrl),
        ],
        const SizedBox(height: 14),
        Divider(height: 1, color: context.enclavd.divider),
        const SizedBox(height: 6),
      ];

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final palette = context.enclavd;

    // The post lives beside the thread on a desktop-sized window, so the
    // comments keep a readable width instead of being one long phone column.
    final commentsList = ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      children: [
        if (!wide && _post != null) ..._header(_post!),
        if (!wide && _postLoading) const _HeaderSkeleton(),
        if (_commentsError != null && _comments.isEmpty)
          AppEmptyState(
            icon: FontAwesomeIcons.solidCommentDots,
            title: 'Could not load comments',
            message: 'Check your connection and try again.',
            actionLabel: 'Try again',
            actionIcon: FontAwesomeIcons.rotateRight,
            onAction: _loadComments,
            compact: true,
          )
        else if (_comments.isEmpty && !_commentsLoading)
          AppEmptyState(
            icon: FontAwesomeIcons.solidCommentDots,
            title: 'No comments yet',
            message: 'Be the first to reply to this post.',
            actionLabel: 'Write a comment',
            actionIcon: FontAwesomeIcons.solidCommentDots,
            onAction: _commentFocus.requestFocus,
            compact: true,
          ),
        CommentsSection(
          comments: _comments,
          loading: _commentsLoading,
          // The empty and error states above own the whole list;
          // the section only handles populated lists from here.
          error: null,
          hasMore: _commentsHasMore,
          loadingMore: _commentsLoadingMore,
          onLoadMore: _loadMoreComments,
          onDelete: _deleteComment,
          onEdit: _editComment,
          onReply: _replyToComment,
          onLike: _toggleCommentLike,
          apiBaseUrl: widget.apiBaseUrl,
          highlightId: widget.highlightCommentId,
        ),
      ],
    );

    // Pinned composer: always within reach of the keyboard.
    final composer = Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(
        color: context.enclavd.card,
        border:
            Border(top: BorderSide(color: context.enclavd.border, width: 1)),
      ),
      child: CommentComposer(
        controller: _commentController,
        focusNode: _commentFocus,
        sending: _commentLock.busy,
        locked: _commentLock.locked,
        replyTarget: _replyTarget,
        onDismissReply: _dismissReplyTarget,
        onSend: _sendComment,
      ),
    );

    final pane = wide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 4,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_post != null) ..._header(_post!),
                      if (_postLoading) const _HeaderSkeleton(),
                    ],
                  ),
                ),
              ),
              VerticalDivider(width: 1, color: palette.divider),
              Expanded(
                flex: 5,
                child: Column(
                  children: [
                    Expanded(child: commentsList),
                    composer,
                  ],
                ),
              ),
            ],
          )
        : Column(
            children: [
              Expanded(child: commentsList),
              composer,
            ],
          );

    return Scaffold(
      body: SafeArea(
        child: DesktopFrame(
          maxWidth: 1120,
          breakpoint: 1000,
          child: Column(
            children: [
              _TopBar(commentCount: _commentCount, onClose: _close),
              Divider(height: 1, color: palette.divider),
              Expanded(child: pane),
            ],
          ),
        ),
      ),
    );
  }
}

/// Header placeholder while the notification path resolves its post.
class _HeaderSkeleton extends StatelessWidget {
  const _HeaderSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ShimmerBox(width: 35, height: 35, shape: BoxShape.circle),
              SizedBox(width: 8),
              ShimmerBox(width: 110, height: 12),
            ],
          ),
          SizedBox(height: 14),
          ShimmerBox(width: 240, height: 12),
          SizedBox(height: 8),
          ShimmerBox(width: 180, height: 12),
        ],
      ),
    );
  }
}

/// Slim top bar: back button + a live comment count.
class _TopBar extends StatelessWidget {
  const _TopBar({required this.commentCount, required this.onClose});
  final int commentCount;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 16, 6),
      child: Row(
        children: [
          AppIconButton(
            icon: FontAwesomeIcons.chevronDown,
            onPressed: onClose,
            tooltip: 'Close',
            size: 36,
          ),
          const SizedBox(width: 4),
          Text(
            'Comments',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: context.enclavd.textPrimary,
            ),
          ),
          const Spacer(),
          // Plain icon + count: no tinted pill around it.
          FaIcon(FontAwesomeIcons.solidCommentDots,
              size: 14, color: context.enclavd.textSecondary),
          const SizedBox(width: 6),
          Text(
            '$commentCount',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.enclavd.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
