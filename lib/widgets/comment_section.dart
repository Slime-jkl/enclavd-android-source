import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/auth_service.dart'; // resolveMediaUrl
import '../api/social_service.dart';
import '../main.dart'; // AppServices.current (mention -> profile resolution)
import '../screens/profile_screen.dart';
import '../theme/enclavd_theme.dart';
import '../utils/content_spans.dart';
import '../utils/db_time.dart';
import 'comment_actions.dart';
import 'comment_owner_menu.dart';
import 'content_actions_sheet.dart';
import 'comment_quote_card.dart';
import 'emoji_picker_sheet.dart';
import 'enclavd_avatar.dart';
import 'replies_toggle.dart';
import 'shimmer.dart';
import 'thread_connector.dart';

/// Scrollable comment list: one thread (root + clamped replies behind a
/// rounded L connector) per top-level comment, plus the load-more seam.
/// The composer lives separately so hosts can pin it at the bottom.
class CommentsSection extends StatefulWidget {
  const CommentsSection({
    super.key,
    required this.comments,
    required this.loading,
    required this.error,
    required this.hasMore,
    required this.loadingMore,
    required this.onLoadMore,
    required this.onDelete,
    required this.onEdit,
    required this.onReply,
    required this.onLike,
    required this.apiBaseUrl,
    this.highlightId,
  });

  final List<Comment> comments;
  final bool loading;
  final String? error;

  final bool hasMore;
  final bool loadingMore;
  final VoidCallback onLoadMore;
  final void Function(Comment) onDelete;
  final void Function(Comment) onEdit;
  final void Function(Comment) onReply;
  final void Function(Comment) onLike;
  final String apiBaseUrl;

  /// The comment the screen was opened ON (a notification tap): its row is
  /// scrolled into view and tinted, and it is revealed if it sits inside a
  /// collapsed reply group or behind a read-more clamp.
  final int? highlightId;

  @override
  State<CommentsSection> createState() => _CommentsSectionState();
}

class _CommentsSectionState extends State<CommentsSection> {
  int? _expandedCommentId;

  // Reply groups the user opened. Default: every group is collapsed
  // behind its 'n replies' toggle until tapped.
  final Set<int> _openThreads = {};

  /// Addresses the highlighted row for the scroll-into-view pass.
  final GlobalKey _highlightKey = GlobalKey();
  bool _highlightScrolled = false;

  @override
  void initState() {
    super.initState();
    _syncHighlight();
  }

  @override
  void didUpdateWidget(CommentsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Comments arrive page by page: the target can show up in any of them.
    if (oldWidget.comments.length != widget.comments.length ||
        oldWidget.highlightId != widget.highlightId) {
      _syncHighlight();
    }
  }

  /// Reveals the highlighted comment: its group opened when it is a nested
  /// reply (groups start collapsed) and its text unclamped when it is long.
  void _syncHighlight() {
    final id = widget.highlightId;
    if (id == null || !widget.comments.any((c) => c.id == id)) return;
    _expandedCommentId = id;
    final root = CommentTree.build(widget.comments).rootOf[id];
    if (root != null && root != id) _openThreads.add(root);
  }

  /// One scroll per screen: the target is in view as the list arrives.
  void _scheduleHighlightScroll() {
    if (_highlightScrolled || widget.highlightId == null) return;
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

  void _toggleReplies(int rootId) {
    setState(() {
      if (!_openThreads.remove(rootId)) _openThreads.add(rootId);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.loading) {
      return const Column(
        children: [
          ShimmerBox(width: double.infinity, height: 40),
          SizedBox(height: 8),
          ShimmerBox(width: double.infinity, height: 40),
        ],
      );
    }
    if (widget.error != null) {
      return Text(widget.error!,
          style: TextStyle(color: context.enclavd.textSecondary));
    }
    final tree = CommentTree.build(widget.comments);
    _scheduleHighlightScroll();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final root in tree.roots)
          CommentThread(
            root: root,
            children: tree.children[root.id] ?? const [],
            parentUsernames: tree.parentUsernames,
            apiBaseUrl: widget.apiBaseUrl,
            onDelete: widget.onDelete,
            onEdit: widget.onEdit,
            onReply: widget.onReply,
            onLike: widget.onLike,
            expandedId: _expandedCommentId,
            onToggle: (id) => setState(() {
              _expandedCommentId = _expandedCommentId == id ? null : id;
            }),
            nestedOpen: _openThreads.contains(root.id),
            onToggleNested: () => _toggleReplies(root.id),
            highlightId: widget.highlightId,
            highlightKey: _highlightKey,
          ),
        if (widget.hasMore)
          Center(
            child: TextButton.icon(
              onPressed: widget.loadingMore ? null : widget.onLoadMore,
              icon: widget.loadingMore
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : FaIcon(FontAwesomeIcons.anglesDown,
                      size: 13, color: context.enclavd.link),
              label: Text(
                  widget.loadingMore ? 'Loading...' : 'Load more comments'),
              style: TextButton.styleFrom(
                foregroundColor: context.enclavd.link,
                textStyle:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
          ),
      ],
    );
  }
}

/// Pinned reply composer: input + send, with a dismissible "Replying to
/// @user" chip when a comment's reply button armed a target.
class CommentComposer extends StatelessWidget {
  const CommentComposer({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.sending,
    required this.locked,
    required this.onSend,
    this.replyTarget,
    this.onDismissReply,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool sending;

  /// A comment is in flight or still cooling down: the send button is dead.
  final bool locked;
  final VoidCallback onSend;

  /// Armed reply target: shows the "Replying to @user" chip above the
  /// input; the target id rides along on submit.
  final Comment? replyTarget;
  final VoidCallback? onDismissReply;

  @override
  Widget build(BuildContext context) {
    final target = replyTarget;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (target != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
              decoration: BoxDecoration(
                color: context.enclavd.cardSecondary.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(10),
                border: Border(
                    left: BorderSide(color: context.enclavd.link, width: 3)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FaIcon(FontAwesomeIcons.reply,
                      size: 12, color: context.enclavd.link),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Replying to @${target.username}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.enclavd.link,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (onDismissReply != null)
                    InkWell(
                      onTap: onDismissReply,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: FaIcon(FontAwesomeIcons.xmark,
                            size: 13, color: context.enclavd.textSecondary),
                      ),
                    ),
                ],
              ),
            ),
          ),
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
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => onSend(),
                // 1000-char cap enforced silently, no counter UI.
                style: TextStyle(
                    fontSize: 14.5, color: context.enclavd.textPrimary),
                cursorColor: context.enclavd.link,
                decoration: InputDecoration(
                  hintText: 'Add a comment...',
                  hintStyle: TextStyle(
                      color: context.enclavd.textSecondary, fontSize: 14.5),
                  filled: true,
                  fillColor: context.enclavd.background,
                  isDense: true,
                  counterText: '',
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: const BorderRadius.all(Radius.circular(12)),
                    borderSide: BorderSide(color: context.enclavd.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: const BorderRadius.all(Radius.circular(12)),
                    borderSide: BorderSide(color: context.enclavd.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: const BorderRadius.all(Radius.circular(12)),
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
            const SizedBox(width: 4),
            _SendButton(
              onSend: onSend,
              sending: sending,
              locked: locked,
            ),
          ],
        ),
      ],
    );
  }
}

/// One top-level comment plus its clamped replies, behind a left rail.
/// The reply group starts collapsed behind a count toggle; expanding
/// reveals the rows (with the L connector) and moves the toggle under
/// them so the group can be closed again.
class CommentThread extends StatelessWidget {
  const CommentThread({
    super.key,
    required this.root,
    required this.children,
    required this.parentUsernames,
    required this.apiBaseUrl,
    required this.onDelete,
    required this.onEdit,
    required this.onReply,
    required this.onLike,
    required this.expandedId,
    required this.onToggle,
    required this.nestedOpen,
    required this.onToggleNested,
    this.highlightId,
    this.highlightKey,
  });

  final Comment root;
  final List<Comment> children;
  final Map<int, String> parentUsernames;
  final String apiBaseUrl;
  final void Function(Comment) onDelete;
  final void Function(Comment) onEdit;
  final void Function(Comment) onReply;
  final void Function(Comment) onLike;
  final int? expandedId;
  final void Function(int id) onToggle;

  /// Whether this thread's nested replies are shown.
  final bool nestedOpen;
  final VoidCallback onToggleNested;

  /// The row to land on (root or nested), addressed by [highlightKey].
  final int? highlightId;
  final GlobalKey? highlightKey;

  @override
  Widget build(BuildContext context) {
    final showRail = children.isNotEmpty && nestedOpen;
    final rootRow = CommentRow(
      // Key by id: new comments prepend, so positional reuse would
      // misattach row state. The highlight target needs a key the section
      // can resolve for the scroll, so it takes the GlobalKey instead.
      key: root.id == highlightId && highlightKey != null
          ? highlightKey!
          : ValueKey(root.id),
      comment: root,
      apiBaseUrl: apiBaseUrl,
      onDelete: onDelete,
      onEdit: onEdit,
      onReply: onReply,
      onLike: onLike,
      expanded: root.id == expandedId,
      onToggle: () => onToggle(root.id),
      highlighted: root.id == highlightId,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showRail)
          // Hang the rail from the root avatar: same x as the child
          // rail (flush block, 28 wide elbow column -> 14 = the avatar's
          // center) but starting BELOW the circle (6 pad + 28 size + 4
          // gap) so the stem floats clear of it at both ends.
          Stack(
            fit: StackFit.passthrough,
            children: [
              Positioned.fill(
                child: RailDrop(
                  color: context.enclavd.border,
                  railX: 14,
                  startY: 38,
                ),
              ),
              rootRow,
            ],
          )
        else
          rootRow,
        if (children.isNotEmpty)
          // Flush reply block: the elbow column (28 wide, rail at its
          // center 14) sits directly under the root avatar's middle.
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (nestedOpen)
                for (var i = 0; i < children.length; i++)
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ThreadElbow(
                          color: context.enclavd.border,
                          elbowY: 20, // child avatar 28 center + 6 pad
                          isLast: i == children.length - 1,
                        ),
                        Expanded(
                          child: CommentRow(
                            key: children[i].id == highlightId &&
                                    highlightKey != null
                                ? highlightKey!
                                : ValueKey(children[i].id),
                            comment: children[i],
                            replyToUsername: parentUsernames[children[i].id],
                            apiBaseUrl: apiBaseUrl,
                            onDelete: onDelete,
                            onEdit: onEdit,
                            onReply: onReply,
                            onLike: onLike,
                            expanded: children[i].id == expandedId,
                            onToggle: () => onToggle(children[i].id),
                            highlighted: children[i].id == highlightId,
                          ),
                        ),
                      ],
                    ),
                  ),
              // Under the last reply: keep the toggle in the reply
              // column (avatar gutter offset), not under the root.
              Row(
                children: [
                  const SizedBox(width: 28),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: RepliesToggle(
                        count: children.length,
                        open: nestedOpen,
                        onTap: onToggleNested,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
      ],
    );
  }
}

class CommentRow extends StatefulWidget {
  const CommentRow({
    super.key,
    required this.comment,
    required this.apiBaseUrl,
    required this.onDelete,
    required this.onEdit,
    required this.onReply,
    required this.onLike,
    required this.expanded,
    required this.onToggle,
    this.replyToUsername,
    this.highlighted = false,
  });

  final Comment comment;
  final String apiBaseUrl;
  final void Function(Comment) onDelete;
  final void Function(Comment) onEdit;

  final void Function(Comment) onReply;
  final void Function(Comment) onLike;

  final bool expanded;

  final VoidCallback onToggle;

  /// Direct reply target, shown as a hint line on nested rows.
  final String? replyToUsername;

  /// Tinted: this is the comment the screen was opened on.
  final bool highlighted;

  @override
  State<CommentRow> createState() => _CommentRowState();
}

class _CommentRowState extends State<CommentRow> {
  bool _hiddenByBlock = false;
  // Owned here so they get disposed; commentContentSpans hands them over.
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

  Comment get comment => widget.comment;

  @override
  void didUpdateWidget(CommentRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.comment.content != widget.comment.content) {
      // Edited text: the span cache and the parsed quote describe the old
      // body, and would paint it again.
      _cachedSpans = null;
      _cachedFor = null;
      _parsedQuote = null;
    }
  }

  CommentQuote? _parsedQuote;
  CommentQuote? get _quote =>
      _parsedQuote ??= parseCommentQuote(comment.content);

  /// The part after any quote prefix; read-more clamps THIS, never the
  /// quoted block.
  String get _body => _quote?.body ?? comment.content;

  String get _visibleContent {
    final content = _body;
    if (_expanded || content.length <= _readMoreLimit) return content;
    final preview = content.substring(0, _readMoreLimit);
    final lastSpace = preview.lastIndexOf(' ');
    // Only cut at a word boundary when it leaves a substantial preview.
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
    // Drop the previous slice's recognizers so none are orphaned.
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
      _openProfile(context, profile.id);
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
      // Never let a link open break the comments.
    }
  }

  Future<void> _openCommentActions() async {
    final services = AppServices.current;
    final action = await showContentActions(
      context,
      title: '@${comment.username}',
      subtitle: 'Comment #${comment.id}',
      canReport: true,
      canBlock: true,
    );
    if (!mounted || action == null) return;
    if (action == ContentAction.report) {
      final reports = services?.reports;
      if (reports == null) return;
      final sent = await showReportContentSheet(
        context,
        reports: reports,
        contentType: 'comment',
        contentId: comment.id,
        reportedUserId: comment.userId,
        snippet: comment.content,
      );
      if (sent && mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(
            content: Text('Report submitted. Thank you.'),
          ));
      }
    } else if (action == ContentAction.block) {
      final blocks = services?.blocks;
      if (blocks == null) return;
      final confirmed = await confirmBlockUser(
        context,
        username: comment.username,
      );
      if (!confirmed || !mounted) return;
      try {
        await blocks.block(comment.userId);
        if (!mounted) return;
        setState(() => _hiddenByBlock = true);
      } catch (_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(
            content: Text('Could not block this account. Please try again.'),
          ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_hiddenByBlock) return const SizedBox.shrink();
    final blocked = comment.isBlocked;
    final nameColor = blocked
        ? context.enclavd.rankName('Blocked')
        : context.enclavd.rankNameFor(comment.rank, comment.nameColor);
    final row = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: comment.isOwner
          ? () => showCommentOwnerMenu(
                context,
                comment: comment,
                apiBaseUrl: widget.apiBaseUrl,
                onDelete: () => widget.onDelete(comment),
              )
          : _openCommentActions,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onTap: () => _openProfile(context, comment.userId),
              child: EnclavdAvatar(
                size: 28,
                url: resolveMediaUrl(widget.apiBaseUrl,
                    avatarPath: comment.profilePictureUrl),
                rank: blocked ? 'Blocked' : comment.rank,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: () => _openProfile(context, comment.userId),
                          child: Text(
                            comment.username,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: nameColor,
                              fontWeight: FontWeight.w600,
                              fontSize: 13.5,
                              decoration:
                                  blocked ? TextDecoration.lineThrough : null,
                              decorationColor: nameColor,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Timestamp closes the header; the actions moved below
                      // the body where they have room to be labelled.
                      Text(
                        relativeTime(comment.createdAtUtc),
                        style: TextStyle(
                            color: context.enclavd.textSecondary,
                            fontSize: 11.5),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  if (_quote != null) ...[
                    CommentQuoteCard(quote: _quote!),
                    const SizedBox(height: 6),
                  ] else if (widget.replyToUsername case final target?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Text(
                        'Replying to @$target',
                        style: TextStyle(
                          color: context.enclavd.link,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  Text.rich(
                    TextSpan(children: _spans()),
                    style: TextStyle(
                      color: context.enclavd.textPrimary,
                      fontSize: 14.5,
                      height: 1.4,
                    ),
                  ),
                  if (_body.length > _readMoreLimit)
                    GestureDetector(
                      onTap: widget.onToggle,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 4),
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
                  // Reply anyone, edit/delete your own.
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: CommentActionsBar(
                        commentId: comment.id,
                        isOwner: comment.isOwner,
                        onReply: () => widget.onReply(comment),
                        onEdit: () => widget.onEdit(comment),
                        likeCount: comment.likeCount,
                        liked: comment.userLiked,
                        onLike: () => widget.onLike(comment),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (!widget.highlighted) return row;
    // No extra padding: the reply rail's geometry is tuned to the avatar's
    // position, so the tint and the rounding carry the marker on their own.
    return Container(
      decoration: BoxDecoration(
        color: const Color(0x1A3B82F6), // site: bg-blue-500/10
        borderRadius: BorderRadius.circular(10),
      ),
      child: row,
    );
  }

  void _openProfile(BuildContext context, int authorId) {
    if (authorId <= 0) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ProfileScreen(userId: authorId)),
    );
  }
}

/// Circular primary send control. Replaces the bare IconButton so the
/// composer has the same emphasis as every other primary action, and keeps
/// the tooltip the tests (and screen readers) look for.
class _SendButton extends StatelessWidget {
  const _SendButton({
    required this.onSend,
    required this.sending,
    required this.locked,
  });

  final VoidCallback onSend;
  final bool sending;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final background = locked ? palette.cardSecondary : palette.primaryButton;
    final foreground =
        locked ? palette.textSecondary : palette.primaryButtonText;
    return Tooltip(
      message: 'Send comment',
      child: Semantics(
        button: true,
        label: 'Send comment',
        enabled: !locked,
        child: InkWell(
          onTap: locked ? null : onSend,
          borderRadius: BorderRadius.circular(999),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: background,
              shape: BoxShape.circle,
            ),
            child: Center(
              child: sending
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: foreground,
                      ),
                    )
                  : FaIcon(FontAwesomeIcons.paperPlane,
                      size: 16, color: foreground),
            ),
          ),
        ),
      ),
    );
  }
}
