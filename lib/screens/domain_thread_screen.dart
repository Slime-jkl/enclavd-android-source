import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/gestures.dart'; // TapGestureRecognizer
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/api_client.dart';
import '../api/auth_service.dart'; // resolveMediaUrl
import '../api/domains_service.dart';
import '../api/feed_service.dart'; // Post
import '../api/posts_service.dart';
import '../api/social_service.dart';
import '../config/app_config.dart';
import '../main.dart'; // AppServices (edit/delete need posts + social)
import '../services/analytics_service.dart';
import '../services/sound_service.dart';
import '../theme/enclavd_theme.dart';
import '../utils/content_spans.dart'; // postContentSpans + commentContentSpans
import '../utils/db_time.dart';
import '../utils/submit_lock.dart';
import '../widgets/content_actions_sheet.dart';
import '../widgets/enclavd_avatar.dart';
import '../widgets/comment_actions.dart';
import '../widgets/comment_editor_sheet.dart';
import '../widgets/comment_owner_menu.dart';
import '../widgets/comment_quote_card.dart';
import '../widgets/emoji_picker_sheet.dart';
import '../widgets/error_view.dart';
import '../widgets/ignite_button.dart';
import '../widgets/ignite_flame_overlay.dart';
import '../widgets/post_actions_sheet.dart';
import '../widgets/post_card.dart'; // PostCarousel
// rankColorFromCssClass
import '../widgets/rank_badge.dart';
import '../widgets/replies_pager.dart';
import '../widgets/shimmer.dart';
import 'compose_screen.dart';
import 'hashtag_screen.dart';
import 'profile_screen.dart';

class DomainThreadScreen extends StatefulWidget {
  const DomainThreadScreen({
    super.key,
    required this.domains,
    required this.postId,
    this.breadcrumbName,
    this.social,
    this.posts,
    this.highlightReplyId,
  });

  final DomainsService domains;
  final int postId;

  /// The category the thread was opened from (breadcrumb leaf).
  final String? breadcrumbName;

  final SocialService? social;
  final PostsService? posts;

  /// Reply to land on - a notification tap: the thread pages back until it
  /// is loaded, then scrolls to it and tints it.
  final int? highlightReplyId;

  @override
  State<DomainThreadScreen> createState() => _DomainThreadScreenState();
}

class _DomainThreadScreenState extends State<DomainThreadScreen> {
  Post? _post;
  List<DomainCategory> _breadcrumb = const [];
  List<Comment> _replies = const [];
  bool _loading = true;
  bool _repliesLoading = true;
  String? _error;
  String? _repliesError;

  // Reply pagination: fixed 20-row pages over the oldest-first reply list
  static const int _repliesPerPage = 20;

  /// Forum replies are a flat, oldest-first list. The API already orders by
  /// date; sorting locally keeps newly appended replies and any API drift in
  /// the same order. IDs break ties and cover older rows without a raw time.
  static int _byReplyDate(Comment a, Comment b) {
    final at = a.createdAtUtc;
    final bt = b.createdAtUtc;
    if (at.isNotEmpty && bt.isNotEmpty) {
      final byTime = at.compareTo(bt);
      if (byTime != 0) return byTime;
    }
    return a.id.compareTo(b.id);
  }

  int _replyPage = 1;
  int _replyPages = 1;

  bool _replyBusy = false; // a page fetch is in flight

  /// Reply ids with a like request in flight (a second tap is ignored).
  final Set<int> _replyLikeBusy = {};

  final _repliesScroll = ScrollController();
  bool _jumpToRepliesEnd = false;

  int? _expandedReplyId;

  /// Addresses the highlighted reply for the scroll-into-view pass.
  final GlobalKey _highlightKey = GlobalKey();
  bool _highlightScrolled = false;

  /// How many pages the highlight seek may walk back through: later replies
  /// can push the target off the newest page, but a deleted one must not
  /// walk the whole thread.
  static const int _highlightMaxPages = 3;

  /// Scrolls the reply list onto the highlighted reply once it has laid out.
  void _scheduleHighlightScroll() {
    if (_highlightScrolled || widget.highlightReplyId == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _highlightKey.currentContext;
      if (!mounted || ctx == null) return;
      _highlightScrolled = true;
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
        alignment: 0.15,
      );
    });
  }

  /// Scrolls the reply list to its newest row once the frame that
  /// changed its content has laid out.
  void _scheduleRepliesEndJump() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_jumpToRepliesEnd || !_repliesScroll.hasClients) {
        _jumpToRepliesEnd = false;
        return;
      }
      _repliesScroll.jumpTo(_repliesScroll.position.maxScrollExtent);
      _jumpToRepliesEnd = false;
    });
  }

  Comment? _quoting;

  final _replyController = TextEditingController();
  final _replyFocus = FocusNode();
  // One reply at a time plus a cooldown, so a spam tap on a slow (or
  // failed) send cannot land the same reply twice.
  final _replyLock = SubmitLock();
  bool _composerOpen = false; // composer at the top of replies, hidden

  AppServices? _services;

  @override
  void initState() {
    super.initState();
    trackScreen('/thread');
    trackEvent('thread_open', props: {'post_id': widget.postId});
    _load();
  }

  @override
  void dispose() {
    _repliesScroll.dispose();
    _replyController.dispose();
    _replyFocus.dispose();
    _replyLock.dispose();
    super.dispose();
  }

  SocialService get _social => widget.social ?? _services!.social;

  PostsService get _posts => widget.posts ?? _services!.posts;

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // Tests inject both services; skip the AppServices dance then.
      // Bounded: a container build that never returns has to land in the
      // error state with a retry, not leave the skeleton up forever.
      if (widget.social == null || widget.posts == null) {
        _services ??= AppServices.current ??
            await AppServices.create().timeout(AppConfig.receiveTimeout);
      }
      final detail = await widget.domains.thread(widget.postId);
      if (!mounted) return;
      setState(() {
        _post = detail.post;
        _breadcrumb = detail.breadcrumb;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.status == 404
            ? 'Thread not found.'
            : (e.message.isNotEmpty ? e.message : 'Could not load the thread.');
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load the thread.';
      });
    }
    await _loadReplies();
  }

  /// Initial reply load: the first page, so a thread always opens at the
  /// top of the discussion.
  Future<void> _loadReplies() async {
    await _fetchReplyPage(1);
    await _seekHighlight();
  }

  /// The reply a notification pointed at can sit on a later page: step
  /// forward until it loads, then scroll onto it.
  Future<void> _seekHighlight() async {
    final target = widget.highlightReplyId;
    if (target == null) return;
    var tries = 0;
    while (mounted &&
        tries < _highlightMaxPages &&
        _replyPage < _replyPages &&
        !_replies.any((r) => r.id == target)) {
      tries++;
      final before = _replies.length;
      await _fetchReplyPage(_replyPage + 1);
      if (_replies.length == before) return; // a failed fetch: stop here
    }
    _scheduleHighlightScroll();
  }

  /// Fetches one grouped reply page (0 = newest) and swaps the list
  /// The old rows stay on screen while the fetch runs
  Future<void> _fetchReplyPage(int page) async {
    final post = _post;
    if (post == null || _replyBusy) return;
    setState(() {
      _replyBusy = true;
      _repliesError = null;
      // Nothing on screen yet (first load / retry): show the shimmer.
      if (_replies.isEmpty) _repliesLoading = true;
    });
    try {
      final result = await _social.forumRepliesPage(
        widget.postId,
        page: page,
        perPage: _repliesPerPage,
      );
      if (!mounted) return;
      setState(() {
        _replies = [...result.comments]..sort(_byReplyDate);
        _replyPage = result.page;
        _replyPages = result.pages;
        _replyBusy = false;
        _repliesLoading = false;
        _setCommentCount(result.total);
      });
      _scheduleRepliesEndJump();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _replyBusy = false;
        _repliesLoading = false;
        if (_replies.isEmpty) {
          _repliesError = 'Could not load replies.';
        }
      });
      if (_replies.isNotEmpty) _toast('Could not load replies.');
    }
  }

  /// Reply to a reply: the composer opens with that reply as the target.
  /// The posted reply still goes into the flat, date-ordered list; the
  /// target is only referenced by parentCommentId, never nested visually.
  void _quoteReply(Comment reply) {
    setState(() {
      _quoting = reply;
      _composerOpen = true;
    });
    _replyController.clear();
    _replyFocus.requestFocus();
  }

  void _toggleComposer() {
    setState(() => _composerOpen = !_composerOpen);
    if (_composerOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _replyFocus.requestFocus();
      });
    }
  }

  void _dismissQuote() => setState(() => _quoting = null);

  Future<void> _sendReply() async {
    final quote = _quoting;
    final content = _replyController.text.trim();
    if (content.isEmpty || !_replyLock.begin()) return;
    setState(() {}); // the send control locks with the attempt
    try {
      final (comment, newCount) = await _social.createComment(
        widget.postId,
        content,
        parentCommentId: quote?.id,
      );
      if (!mounted) return;
      trackEvent(quote != null ? 'reply_created' : 'comment_created', props: {
        'post_id': widget.postId,
        'comment_id': comment.id,
      });
      setState(() {
        // Append locally (the tree places the reply under its root on
        // the next build) instead of refetching, so the fresh reply
        // never flickers out of view mid-page, the pager refetches when
        // the user navigates. A sent reply rides at the list end.
        // A retried send can answer with the row it already stored:
        // same id, so it must not paint a second card.
        if (!_replies.any((r) => r.id == comment.id)) {
          _replies = [..._replies, comment]..sort(_byReplyDate);
        }
        _quoting = null;
        _jumpToRepliesEnd = true;
        // Keep the OP card's count in sync.
        _setCommentCount(newCount);
      });
      _scheduleRepliesEndJump();
      _replyController.clear();
      FocusScope.of(context).unfocus();
    } catch (e) {
      if (!mounted) return;
      _toast(friendlyErrorText(e));
    } finally {
      // Cooldown on the way out of every attempt - a spam tap right
      // after a send goes nowhere.
      _replyLock.end(_onReplyLockFree);
    }
  }

  void _onReplyLockFree() {
    if (mounted) setState(() {});
  }

  /// Drops a comment and its whole subtree from the local list (the
  /// server deletes the subtree too).
  void _dropSubtree(int id) {
    final toDrop = <int>{id};
    var grew = true;
    while (grew) {
      grew = false;
      for (final c in _replies) {
        if (c.parentCommentId != null &&
            toDrop.contains(c.parentCommentId) &&
            !toDrop.contains(c.id)) {
          toDrop.add(c.id);
          grew = true;
        }
      }
    }
    _replies = _replies.where((c) => !toDrop.contains(c.id)).toList();
  }

  void _replaceReply(int id, Comment next) {
    _replies = [
      for (final r in _replies) r.id == id ? next : r,
    ];
  }

  /// Optimistic like on one reply; the OP's own like counter is unrelated.
  Future<void> _toggleReplyLike(Comment reply) async {
    if (!_replyLikeBusy.add(reply.id)) return;
    final liked = !reply.userLiked;
    final count = liked
        ? reply.likeCount + 1
        : (reply.likeCount > 0 ? reply.likeCount - 1 : 0);
    setState(() => _replaceReply(reply.id, reply.withLike(count, liked)));
    try {
      final result = await _social.toggleCommentLike(reply.id);
      if (!mounted) return;
      trackEvent('comment_liked', props: {
        'comment_id': reply.id,
        'liked': result.liked,
      });
      final current = _replies.firstWhere(
        (r) => r.id == reply.id,
        orElse: () => reply,
      );
      setState(() => _replaceReply(
          reply.id, current.withLike(result.likeCount, result.liked)));
    } catch (_) {
      if (!mounted) return;
      setState(() => _replaceReply(reply.id, reply));
      _toast('Could not update the like.');
    } finally {
      _replyLikeBusy.remove(reply.id);
    }
  }

  Future<void> _deleteReply(Comment comment) async {
    try {
      final newCount = await _social.deleteComment(comment.id, widget.postId);
      if (!mounted) return;
      setState(() {
        _dropSubtree(comment.id);
        _setCommentCount(newCount);
      });
    } catch (_) {
      if (!mounted) return;
      _toast('Could not delete the reply.');
    }
  }

  /// Edits your own reply. The quote above it comes from the reply target,
  /// not the stored text, so only the body is handed to the sheet.
  Future<void> _editReply(Comment comment) async {
    final saved = await showCommentEditor(
      context,
      title: 'Edit reply',
      initialText: parseCommentQuote(comment.content)?.body ?? comment.content,
      onSubmit: (text) => _social.updateComment(
        comment.id,
        text,
        originalContent: comment.content,
      ),
    );
    if (saved == null || !mounted) return;
    setState(() {
      _replies = [
        for (final r in _replies) r.id == comment.id ? r.withContent(saved) : r,
      ];
    });
    _toast('Reply updated');
  }

  /// Only the reply count moves here: the OP card owns what it shows for likes
  /// and ignites, and reports those back separately.
  void _setCommentCount(int count) {
    final post = _post;
    if (post != null) _post = post.copyWithEngagement(commentCount: count);
  }

  /// The OP card changed its own like/ignite state; hold the copy a rebuilt
  /// card reads (the card is disposed like any other when it leaves the cache
  /// extent, including behind a long reply list).
  void _postUpdated(Post post) {
    setState(() => _post = post);
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _editPost(Post post) async {
    final saved = await ComposeScreen.open(context, post: post);
    if (saved == true && mounted) _load();
  }

  Future<void> _deletePost(Post post) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete this thread?'),
        content: const Text('This cannot be undone. The post and its image '
            '(if any) will be permanently removed.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('Delete',
                style: TextStyle(color: context.enclavd.likeActive)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _posts.deletePost(postId: post.id, content: post.content);
      if (!mounted) return;
      _toast('Thread deleted');
      Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (!mounted) return;
      _toast(e.message);
    } catch (_) {
      if (!mounted) return;
      _toast('Could not delete the thread.');
    }
  }

  String get _title {
    // The leaf category name is the AppBar title (the site's breadcrumb trail).
    if (_breadcrumb.isNotEmpty) {
      return _breadcrumb.last.name;
    }
    return widget.breadcrumbName ?? 'Thread';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_title),
      ),
      body: SafeArea(child: _buildBody()),
    );
  }

  Widget _buildBody() {
    // The highlighted reply may already be loaded: get the scroll in as
    // soon as it has a layout.
    _scheduleHighlightScroll();
    final error = _error;
    if (error != null) {
      return ErrorView(message: error, onRetry: _load);
    }
    final post = _post;
    if (_loading || post == null) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: const _ThreadSkeleton(),
        ),
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          controller: _repliesScroll,
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 18),
          children: [
            _ForumPostCard(
              key: ValueKey(post.id),
              post: post,
              apiBaseUrl: AppConfig.apiBaseUrl,
              social: _social,
              onEditPost: _editPost,
              onDeletePost: _deletePost,
              onPostUpdated: _postUpdated,
            ),
            // Reply composer at the top of the replies, hidden until the
            // "Reply" button reveals it (site: comment_list card).
            if (_composerOpen)
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: context.enclavd.border),
                  ),
                ),
                child: _ReplyComposer(
                  controller: _replyController,
                  focusNode: _replyFocus,
                  sending: _replyLock.busy,
                  locked: _replyLock.locked,
                  onSend: _sendReply,
                  quote: _quoting,
                  onDismissQuote: _dismissQuote,
                ),
              ),
            _RepliesHeader(count: post.commentCount, onReply: _toggleComposer),
            if (_repliesLoading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: Center(child: ShimmerBox(width: 140, height: 20)),
              )
            else if (_repliesError != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(_repliesError!,
                        style: TextStyle(
                            fontSize: 12.5,
                            color: context.enclavd.textSecondary)),
                    TextButton(
                      onPressed: _loadReplies,
                      child:
                          const Text('Retry', style: TextStyle(fontSize: 12.5)),
                    ),
                  ],
                ),
              )
            else if (_replies.isEmpty)
              // Site empty state (domain_comment_list: "No replies yet.").
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Center(
                  child: Text('No replies yet - start the discussion.',
                      style: TextStyle(
                          fontSize: 13, color: context.enclavd.textSecondary)),
                ),
              )
            else ...[
              // One pager above the first reply, one under the last. Single-
              // page threads skip both so short discussions stay clean.
              if (_replyPages > 1) ...[
                RepliesPager(
                  page: _replyPage,
                  pages: _replyPages,
                  busy: _replyBusy,
                  onPage: _fetchReplyPage,
                ),
                const SizedBox(height: 6),
              ],
              // Flat reply list, oldest first. A reply that answers another
              // one stays at its own date position: no quote block, no nesting.
              for (final reply in _replies)
                _ForumReplyCard(
                  // The target takes the GlobalKey the scroll resolves.
                  key: reply.id == widget.highlightReplyId
                      ? _highlightKey
                      : ValueKey(reply.id),
                  reply: reply,
                  apiBaseUrl: AppConfig.apiBaseUrl,
                  onDelete: _deleteReply,
                  onEdit: _editReply,
                  onReply: _quoteReply,
                  onLike: _toggleReplyLike,
                  expanded: reply.id == _expandedReplyId,
                  highlighted: reply.id == widget.highlightReplyId,
                  onToggle: () => setState(() {
                    _expandedReplyId =
                        _expandedReplyId == reply.id ? null : reply.id;
                  }),
                ),
              if (_replyPages > 1)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: RepliesPager(
                    page: _replyPage,
                    pages: _replyPages,
                    busy: _replyBusy,
                    onPage: _fetchReplyPage,
                  ),
                ),
            ],
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}

class _ForumPostCard extends StatefulWidget {
  const _ForumPostCard({
    super.key,
    required this.post,
    required this.apiBaseUrl,
    required this.social,
    this.onEditPost,
    this.onDeletePost,
    this.onPostUpdated,
  });

  final Post post;
  final String apiBaseUrl;
  final SocialService social;

  final void Function(Post post)? onEditPost;
  final void Function(Post post)? onDeletePost;

  /// Reports the engagement this card shows back to the screen, which holds the
  /// post: the State below dies with the card when it scrolls out of the cache
  /// extent, and the rebuild reads the screen's copy.
  final void Function(Post post)? onPostUpdated;

  @override
  State<_ForumPostCard> createState() => _ForumPostCardState();
}

class _ForumPostCardState extends State<_ForumPostCard>
    with IgniteFlamePlayer<_ForumPostCard> {
  bool _hiddenByBlock = false;
  late int _likeCount;
  late bool _liked;
  late int _igniteCount;
  late bool _ignited;
  bool _likeBusy = false;

  // Cached per CONTENT, not State lifetime: an edit must invalidate them.
  final List<TapGestureRecognizer> _recognizers = [];
  List<InlineSpan>? _cachedSpans;
  String? _cachedContent;
  Color? _cachedLinkColor; // palette the cache was tokenized with

  Post get post => widget.post;

  @override
  void initState() {
    super.initState();
    _likeCount = post.likeCount;
    _liked = post.userLiked;
    _igniteCount = post.igniteCount;
    _ignited = post.userIgnited;
  }

  /// Hand the screen what this card shows now, so a rebuilt card restores it.
  void _reportUp() {
    widget.onPostUpdated?.call(post.copyWithEngagement(
      likeCount: _likeCount,
      userLiked: _liked,
      igniteCount: _igniteCount,
      userIgnited: _ignited,
    ));
  }

  @override
  void didUpdateWidget(_ForumPostCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post.content != post.content) {
      _cachedSpans = null;
      _cachedContent = null;
    }
    // A reload is authoritative while no like is in flight.
    final old = oldWidget.post;
    if (!_likeBusy) {
      if (old.userLiked != post.userLiked) _liked = post.userLiked;
      if (old.likeCount != post.likeCount) _likeCount = post.likeCount;
      if (old.userIgnited != post.userIgnited) _ignited = post.userIgnited;
      if (old.igniteCount != post.igniteCount) {
        _igniteCount = post.igniteCount;
      }
    }
  }

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  List<InlineSpan> _spans() {
    final content = post.content;
    final linkColor = context.enclavd.link;
    if (_cachedContent == content &&
        _cachedSpans != null &&
        _cachedLinkColor == linkColor) {
      return _cachedSpans!;
    }
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
    final spans = postContentSpans(
      content,
      linkColor: linkColor,
      onHashtag: (tag) => _openHashtag(tag),
      onUrl: (url) => _openUrl(url),
      recognizers: _recognizers,
    );
    _cachedSpans = spans;
    _cachedContent = content;
    _cachedLinkColor = linkColor;
    return spans;
  }

  void _openHashtag(String tag) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => HashtagScreen(tag: tag),
    ));
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // Never let a link open break the card.
    }
  }

  /// The ignite control lights itself; the OP takes the like it carried and
  /// plays the flame, on a grant and on a re-press.
  void _onIgniteResult(IgniteResult result) {
    setState(() {
      if (result.likeCount > 0) _likeCount = result.likeCount;
      if (result.granted) _liked = true;
      _ignited = true;
      _igniteCount = result.countAfter(_igniteCount);
    });
    playIgniteFlame();
    _reportUp();
  }

  Future<void> _toggleLike() async {
    if (_likeBusy) return;
    setState(() {
      _likeBusy = true;
      _liked = !_liked;
      _likeCount += _liked ? 1 : -1;
    });
    _reportUp();
    if (_liked) {
      SoundService.instance.like();
    }
    try {
      final result = await widget.social.toggleLike(post.id);
      if (!mounted) return;
      trackEvent('post_liked', props: {
        'post_id': post.id,
        'liked': result.liked,
      });
      setState(() {
        _liked = result.liked;
        _likeCount = result.likeCount;
        _likeBusy = false;
      });
      _reportUp();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _liked = !_liked; // roll back
        _likeCount += _liked ? 1 : -1;
        _likeBusy = false;
      });
      _reportUp();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
            const SnackBar(content: Text('Could not update the like.')));
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openPostActions(LongPressStartDetails details) async {
    final services = AppServices.current;
    final action = await showPostActions(
      context,
      post: post,
      canEdit: post.isOwner && widget.onEditPost != null,
      canDelete: post.isOwner && widget.onDeletePost != null,
      canReport: !post.isOwner,
      canBlock: !post.isOwner,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case PostAction.edit:
        widget.onEditPost?.call(post);
      case PostAction.delete:
        widget.onDeletePost?.call(post);
      case PostAction.report:
        final reports = services?.reports;
        if (reports == null) {
          _toast('Reporting is unavailable right now.');
          return;
        }
        final sent = await showReportContentSheet(
          context,
          reports: reports,
          contentType: 'post',
          contentId: post.id,
          reportedUserId: post.authorId,
          snippet: post.content,
        );
        if (sent && mounted) _toast('Report submitted. Thank you.');
      case PostAction.less:
      case PostAction.hide:
      case PostAction.muteAuthor:
      case PostAction.why:
        // Feed tuning is offered only by the feed's PostCard callback.
        return;
      case PostAction.block:
      case PostAction.unblock:
        final blocks = services?.blocks;
        if (blocks == null) {
          _toast('Blocking is unavailable right now.');
          return;
        }
        final blocking = action == PostAction.block;
        final confirmed = await confirmBlockUser(
          context,
          username: post.username,
          unblock: !blocking,
        );
        if (!confirmed || !mounted) return;
        try {
          if (blocking) {
            await blocks.block(post.authorId);
          } else {
            await blocks.unblock(post.authorId);
          }
          if (!mounted) return;
          if (blocking) {
            setState(() => _hiddenByBlock = true);
            _toast('Blocked @${post.username}.');
          } else {
            _toast('Unblocked @${post.username}.');
          }
        } catch (_) {
          if (!mounted) return;
          _toast('Could not update the block. Please try again.');
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_hiddenByBlock) return const SizedBox.shrink();
    return Stack(
      clipBehavior: Clip.none,
      children: [
        // Long press opens the post drawer (id, stamps, edit/delete).
        GestureDetector(
          onLongPressStart: _openPostActions,
          child: _card(context),
        ),
        // The site's ignite flame, over the card it was played on.
        if (flamePlaying)
          Positioned.fill(
            child: IgnorePointer(child: flameLayer),
          ),
      ],
    );
  }

  Widget _card(BuildContext context) {
    final palette = context.enclavd;
    return Container(
      padding: const EdgeInsets.only(top: 6, bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // One compact identity line: author, rank, age. The thread is the
          // page, so the OP is not boxed into a card.
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              GestureDetector(
                onTap: () => _openProfile(context, post.authorId),
                child: EnclavdAvatar(
                  size: 42,
                  url: resolveMediaUrl(widget.apiBaseUrl,
                      avatarPath: post.profilePictureUrl),
                  rank: post.isBlocked ? 'Blocked' : post.rank,
                  square: true,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: GestureDetector(
                        onTap: () => _openProfile(context, post.authorId),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                post.username,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: post.isBlocked
                                      ? palette.rankName('Blocked')
                                      : palette.rankName(post.rank),
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14.5,
                                  decoration: post.isBlocked
                                      ? TextDecoration.lineThrough
                                      : null,
                                  decorationColor: palette.rankName('Blocked'),
                                ),
                              ),
                            ),
                            if (post.warningCount > 0) ...[
                              const SizedBox(width: 6),
                              FaIcon(FontAwesomeIcons.triangleExclamation,
                                  color: palette.warning, size: 12),
                              const SizedBox(width: 3),
                              Text('${post.warningCount}',
                                  style: TextStyle(
                                      color: palette.warning, fontSize: 10)),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    RankBadge(rank: post.rank),
                    const SizedBox(width: 8),
                    Text(
                      relativeTime(post.createdAt),
                      style: TextStyle(
                          color: palette.textSecondary,
                          fontSize: 11,
                          fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          // Forums don't clamp the OP's content. A little more leading than a
          // feed row makes it read as the article the replies answer.
          Text.rich(
            TextSpan(children: _spans()),
            style: TextStyle(
                color: palette.textPrimary, fontSize: 16.5, height: 1.55),
          ),
          if (post.galleryImages.isNotEmpty) ...[
            const SizedBox(height: 16),
            PostCarousel(post: post, apiBaseUrl: widget.apiBaseUrl),
          ],
          const SizedBox(height: 16),
          Container(height: 1, color: palette.divider),
          const SizedBox(height: 4),
          Row(
            children: [
              Semantics(
                button: true,
                label: _liked ? 'Remove like' : 'Like thread',
                child: InkWell(
                  onTap: _toggleLike,
                  borderRadius: BorderRadius.circular(6),
                  child: ConstrainedBox(
                    constraints:
                        const BoxConstraints(minWidth: 44, minHeight: 40),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          FaIcon(
                            FontAwesomeIcons.solidHeart,
                            size: 17,
                            color: _liked
                                ? palette.likeActive
                                : palette.textSecondary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '$_likeCount',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: _liked
                                  ? palette.likeActive
                                  : palette.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Semantics(
                label: '${post.commentCount} comments',
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FaIcon(FontAwesomeIcons.solidCommentDots,
                        size: 15, color: palette.textSecondary),
                    const SizedBox(width: 6),
                    Text(
                      '${post.commentCount}',
                      style: const TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              IgniteButton(
                postId: post.id,
                ignited: _ignited,
                count: _igniteCount,
                social: widget.social,
                size: 20,
                onResult: _onIgniteResult,
              ),
              if (post.lastReplyAt != null &&
                  post.lastReplyUsername != null) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      style: TextStyle(
                          fontSize: 10.5, color: palette.textSecondary),
                      children: [
                        TextSpan(
                            text:
                                'Last reply ${relativeTime(post.lastReplyAt!)} @'),
                        TextSpan(
                          text: post.lastReplyUsername!,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: post.lastReplyActive == 'false'
                                ? palette.rankName('Blocked')
                                : palette
                                    .rankName(post.lastReplyRank ?? 'Member'),
                          ),
                        ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Container(height: 1, color: palette.divider),
        ],
      ),
    );
  }

  void _openProfile(BuildContext context, int authorId) {
    if (authorId <= 0) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ProfileScreen(userId: authorId),
    ));
  }
}

class _RepliesHeader extends StatelessWidget {
  const _RepliesHeader({required this.count, required this.onReply});

  final int count;
  final VoidCallback onReply;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 24, 0, 6),
      child: Row(
        children: [
          Text(
            count == 1 ? '1 REPLY' : '$count REPLIES',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.3,
              color: context.enclavd.textSecondary,
            ),
          ),
          const Spacer(),
          Semantics(
            button: true,
            label: 'Write a reply',
            child: InkWell(
              key: const Key('replyToggle'),
              onTap: onReply,
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 2, vertical: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FaIcon(FontAwesomeIcons.reply,
                        size: 12, color: context.enclavd.link),
                    const SizedBox(width: 6),
                    Text(
                      'Reply',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: context.enclavd.link,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ForumReplyCard extends StatefulWidget {
  const _ForumReplyCard({
    super.key,
    required this.reply,
    required this.apiBaseUrl,
    required this.onDelete,
    required this.onEdit,
    required this.onReply,
    required this.onLike,
    required this.expanded,
    required this.onToggle,
    this.highlighted = false,
  });

  final Comment reply;
  final String apiBaseUrl;
  final void Function(Comment) onDelete;
  final void Function(Comment) onEdit;

  final void Function(Comment) onReply;
  final void Function(Comment) onLike;

  final bool expanded;

  final VoidCallback onToggle;

  /// Tinted: this is the reply the screen was opened on.
  final bool highlighted;

  @override
  State<_ForumReplyCard> createState() => _ForumReplyCardState();
}

class _ForumReplyCardState extends State<_ForumReplyCard> {
  final List<TapGestureRecognizer> _recognizers = [];
  List<InlineSpan>? _cachedSpans;
  String? _cachedFor; // 'full' | 'short' slice the cache holds
  Color? _cachedLinkColor; // palette the cache was tokenized with

  static const int _readMoreLimit = 200;
  bool get _expanded => widget.expanded;

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  Comment get reply => widget.reply;

  @override
  void didUpdateWidget(_ForumReplyCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reply.content != widget.reply.content) {
      // Edited text: the span cache and the resolved quote belong to the
      // old body.
      _cachedSpans = null;
      _cachedFor = null;
      _parsedQuote = null;
      _quoteResolved = false;
    }
  }

  CommentQuote? _parsedQuote;
  bool _quoteResolved = false;

  /// Quoted context shown above the reply: the target the server resolved
  /// from parent_comment_id wins, so every reply shows what it answers no
  /// matter where it was written. The stored '@user wrote:' prefix stays as
  /// the fallback for rows written before the target was the source of truth.
  CommentQuote? get _quote {
    if (!_quoteResolved) {
      _quoteResolved = true;
      final legacy = parseCommentQuote(reply.content);
      final target = reply.parentUsername;
      _parsedQuote = (target != null && target.isNotEmpty)
          ? CommentQuote(
              target: target,
              text: reply.parentExcerpt ?? '',
              // A legacy row keeps its prefix out of the body even when the
              // target resolves, or the raw text would render under the card.
              body: legacy?.body ?? reply.content,
            )
          : legacy;
    }
    return _parsedQuote;
  }

  /// The part after any quote prefix; read-more clamps THIS, never the
  /// quoted block.
  String get _body => _quote?.body ?? reply.content;

  String get _visibleContent {
    final content = _body;
    if (_expanded || content.length <= _readMoreLimit) return content;
    final preview = content.substring(0, _readMoreLimit);
    final lastSpace = preview.lastIndexOf(' ');
    return lastSpace > _readMoreLimit * 0.6
        ? content.substring(0, lastSpace)
        : preview;
  }

  List<InlineSpan> _spans() {
    final key = _expanded ? 'full' : 'short';
    final linkColor = context.enclavd.link;
    if (_cachedFor == key &&
        _cachedSpans != null &&
        _cachedLinkColor == linkColor) {
      return _cachedSpans!;
    }
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
    final text = _visibleContent;
    final spans = commentContentSpans(
      text,
      linkColor: linkColor,
      onMention: (username) => _openMention(username),
      onUrl: (url) => _openUrl(url),
      recognizers: _recognizers,
    );
    if (text.length < _body.length) {
      spans.add(const TextSpan(text: '...'));
    }
    _cachedSpans = spans;
    _cachedFor = key;
    _cachedLinkColor = linkColor;
    return spans;
  }

  Future<void> _openMention(String username) async {
    final services = AppServices.current ?? await AppServices.create();
    if (!mounted) return;
    try {
      final profile = await services.profile.fetchProfileByUsername(username);
      if (!mounted || profile.id <= 0) return;
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ProfileScreen(userId: profile.id),
      ));
    } catch (_) {
      // Unknown username: plain text, no error UI.
    }
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // Never let a link open break the replies.
    }
  }

  @override
  Widget build(BuildContext context) {
    final blocked = reply.isBlocked;
    final nameColor = blocked
        ? context.enclavd.rankName('Blocked')
        : context.enclavd.rankNameFor(reply.rank, reply.nameColor);
    final card = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: reply.isOwner
          ? () => showCommentOwnerMenu(
                context,
                comment: reply,
                apiBaseUrl: widget.apiBaseUrl,
                onDelete: () => widget.onDelete(reply),
              )
          : null,
      child: Container(
        // A flat conversation row. The notification target keeps the same
        // tint it always had, but wears it as a left rule rather than a
        // floating card.
        decoration: BoxDecoration(
          color: widget.highlighted
              ? Color.alphaBlend(const Color(0x1A3B82F6), context.enclavd.card)
              : null,
          border: Border(
            left: widget.highlighted
                ? BorderSide(color: context.enclavd.link, width: 2)
                : BorderSide.none,
            bottom: BorderSide(
                color: context.enclavd.divider.withValues(alpha: 0.55)),
          ),
        ),
        padding: EdgeInsets.fromLTRB(widget.highlighted ? 12 : 0, 14, 0, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onTap: () => _openProfile(context, reply.userId),
              child: EnclavdAvatar(
                size: 36,
                url: resolveMediaUrl(widget.apiBaseUrl,
                    avatarPath: reply.profilePictureUrl),
                rank: reply.isBlocked ? 'Blocked' : reply.rank,
                square: true,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Identity and age share one line, keeping the conversation
                  // dense enough to scan.
                  Row(
                    children: [
                      Flexible(
                        child: GestureDetector(
                          onTap: () => _openProfile(context, reply.userId),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  reply.username,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: nameColor,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12.5,
                                    decoration: blocked
                                        ? TextDecoration.lineThrough
                                        : null,
                                    decorationColor: nameColor,
                                  ),
                                ),
                              ),
                              if (reply.hasWarnings) ...[
                                const SizedBox(width: 5),
                                FaIcon(FontAwesomeIcons.triangleExclamation,
                                    color: context.enclavd.warning, size: 11),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                      RankBadge(rank: reply.rank),
                      const SizedBox(width: 8),
                      Text(
                        relativeTime(reply.createdAtUtc),
                        style: TextStyle(
                            color: context.enclavd.textSecondary, fontSize: 11),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  // The target is quoted inline; the reply itself stays a
                  // flat, date-ordered row rather than a nested child.
                  if (_quote != null) ...[
                    CommentQuoteCard(quote: _quote!),
                    const SizedBox(height: 8),
                  ],
                  Text.rich(
                    TextSpan(children: _spans()),
                    style: TextStyle(
                        color: context.enclavd.textPrimary,
                        fontSize: 14.5,
                        height: 1.5),
                  ),
                  if (_body.length > _readMoreLimit)
                    GestureDetector(
                      onTap: widget.onToggle,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          _expanded ? 'Show less' : 'Read more',
                          style: TextStyle(
                            color: context.enclavd.link,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: CommentActionsBar(
                      commentId: reply.id,
                      isOwner: reply.isOwner,
                      onReply: () => widget.onReply(reply),
                      onEdit: () => widget.onEdit(reply),
                      likeCount: reply.likeCount,
                      liked: reply.userLiked,
                      onLike: () => widget.onLike(reply),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    return card;
  }

  void _openProfile(BuildContext context, int authorId) {
    if (authorId <= 0) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ProfileScreen(userId: authorId),
    ));
  }
}

class _ReplyComposer extends StatelessWidget {
  const _ReplyComposer({
    required this.controller,
    required this.focusNode,
    required this.sending,
    required this.locked,
    required this.onSend,
    this.quote,
    this.onDismissQuote,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool sending;

  /// A reply is in flight or still cooling down: the send button is dead.
  final bool locked;
  final VoidCallback onSend;

  final Comment? quote;
  final VoidCallback? onDismissQuote;

  @override
  Widget build(BuildContext context) {
    // Sits between the thread rule and the replies ledger.
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (quote != null) ...[
            _QuoteBanner(quote: quote!, onDismiss: onDismissQuote),
            const SizedBox(height: 6),
          ],
          Row(
            // Stays aligned with the input's center as it grows.
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  focusNode: focusNode,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: 1000,
                  // Enter inserts a newline; the send button submits.
                  style: TextStyle(
                      fontSize: 14, color: context.enclavd.textPrimary),
                  cursorColor: context.enclavd.link,
                  // 1000-char cap enforced silently, no counter.
                  decoration: InputDecoration(
                    hintText: 'Reply...',
                    hintStyle: TextStyle(
                        color: context.enclavd.textSecondary, fontSize: 14),
                    filled: true,
                    fillColor: context.enclavd.background,
                    isDense: true,
                    counterText: '',
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: const BorderRadius.all(Radius.circular(10)),
                      borderSide: BorderSide(color: context.enclavd.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: const BorderRadius.all(Radius.circular(10)),
                      borderSide: BorderSide(color: context.enclavd.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: const BorderRadius.all(Radius.circular(10)),
                      borderSide:
                          BorderSide(color: context.enclavd.link, width: 2),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              EmojiPickerButton(
                controller: controller,
                focusNode: focusNode,
                maxLength: 1000,
              ),
              IconButton(
                onPressed: locked ? null : onSend,
                icon: sending
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : FaIcon(FontAwesomeIcons.paperPlane,
                        size: 18,
                        color: locked
                            ? context.enclavd.textSecondary
                            : context.enclavd.link),
                tooltip: 'Send reply',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _QuoteBanner extends StatelessWidget {
  const _QuoteBanner({required this.quote, required this.onDismiss});

  final Comment quote;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final collapsed = quote.content.replaceAll(RegExp(r'\s+'), ' ').trim();
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
      decoration: BoxDecoration(
        color: context.enclavd.cardSecondary.withValues(alpha: 0.35),
        border: Border(
          left: BorderSide(color: context.enclavd.link, width: 2),
          bottom:
              BorderSide(color: context.enclavd.divider.withValues(alpha: 0.4)),
        ),
      ),
      child: Row(
        children: [
          FaIcon(FontAwesomeIcons.quoteLeft,
              size: 13, color: context.enclavd.link),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Replying to @${quote.username}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: context.enclavd.link,
                  ),
                ),
                const SizedBox(height: 2),
                Text.rich(
                  TextSpan(children: plainEmojiSpans(collapsed)),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 12, color: context.enclavd.textSecondary),
                ),
              ],
            ),
          ),
          if (onDismiss != null)
            InkWell(
              onTap: onDismiss,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: FaIcon(FontAwesomeIcons.xmark,
                    size: 14, color: context.enclavd.textSecondary),
              ),
            ),
        ],
      ),
    );
  }
}

/// Loading chrome for the thread article and its conversation ledger, so the
/// first paint has the same rhythm as the loaded page.
class _ThreadSkeleton extends StatelessWidget {
  const _ThreadSkeleton();

  @override
  Widget build(BuildContext context) {
    final line = context.enclavd.divider.withValues(alpha: 0.55);
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
      children: [
        const Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ShimmerBox(width: 42, height: 42, borderRadius: 10),
            SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      ShimmerBox(width: 112, height: 13),
                      SizedBox(width: 8),
                      ShimmerBox(width: 52, height: 17, borderRadius: 5),
                      SizedBox(width: 8),
                      ShimmerBox(width: 24, height: 9),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),
        const ShimmerBox(width: double.infinity, height: 17),
        const SizedBox(height: 9),
        const ShimmerBox(width: 240, height: 14),
        const SizedBox(height: 18),
        const ShimmerBox(width: double.infinity, height: 180, borderRadius: 12),
        const SizedBox(height: 18),
        Container(height: 1, color: line),
        const SizedBox(height: 12),
        const Row(
          children: [
            ShimmerBox(width: 18, height: 18, borderRadius: 4),
            SizedBox(width: 6),
            ShimmerBox(width: 12, height: 11),
            SizedBox(width: 18),
            ShimmerBox(width: 18, height: 18, borderRadius: 4),
            SizedBox(width: 6),
            ShimmerBox(width: 12, height: 11),
            SizedBox(width: 18),
            ShimmerBox(width: 18, height: 18, borderRadius: 4),
            Spacer(),
            ShimmerBox(width: 90, height: 9),
          ],
        ),
        const SizedBox(height: 10),
        Container(height: 1, color: line),
        const SizedBox(height: 32),
        const Row(
          children: [
            ShimmerBox(width: 80, height: 10),
            Spacer(),
            ShimmerBox(width: 56, height: 10),
          ],
        ),
        const SizedBox(height: 20),
        for (var i = 0; i < 3; i++) ...[
          const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ShimmerBox(width: 36, height: 36, borderRadius: 9),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        ShimmerBox(width: 84, height: 12),
                        SizedBox(width: 7),
                        ShimmerBox(width: 48, height: 14, borderRadius: 4),
                        SizedBox(width: 8),
                        ShimmerBox(width: 22, height: 9),
                      ],
                    ),
                    SizedBox(height: 10),
                    ShimmerBox(width: double.infinity, height: 12),
                    SizedBox(height: 7),
                    ShimmerBox(width: 170, height: 12),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Container(height: 1, color: line),
          const SizedBox(height: 16),
        ],
      ],
    );
  }
}
