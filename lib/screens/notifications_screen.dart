import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import '../api/messages_service.dart'; // parseDbTime (DB UTC wall-clock)
import '../api/notifications_service.dart';
import '../config/app_config.dart';
import '../main.dart'; // AppServices (tap routing needs the session)
import '../services/analytics_service.dart';
import '../services/realtime_service.dart';
import '../services/social_notifications.dart';
import '../theme/enclavd_theme.dart';
import '../utils/html_entities.dart';
import '../widgets/enclavd_avatar.dart';
import '../widgets/enclavd_image.dart';
import '../widgets/shimmer.dart';
import '../widgets/ui/app_empty_state.dart';
import '../widgets/ui/app_loading.dart';
import '../widgets/ui/app_motion.dart';
import 'comments_screen.dart';
import 'domain_thread_screen.dart';
import 'post_detail_screen.dart';
import 'profile_screen.dart';
import 'ticket_detail_screen.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({
    super.key,
    required this.notifications,
    required this.realtime,
    this.embedded = false,
  });

  final NotificationsService notifications;
  final RealtimeService realtime;

  /// Desktop popover mode: no Scaffold or app bar, the panel draws its own
  /// compact header instead of taking over the window.
  final bool embedded;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  List<AppNotification>? _items; // null = loading
  String? _error;
  StreamSubscription<RealtimeEvent>? _realtimeSub;
  final ScrollController _scroll = ScrollController();
  int _lastId = 0; // oldest bundle on screen: the next page's cursor
  bool _hasMore = false;
  bool _loadingMore = false;

  @override
  void initState() {
    super.initState();
    trackScreen('/notifications');
    // The drawer is open, so the live path must not also pop a notification.
    SocialNotifications.instance?.setDrawerOpen(true);
    _scroll.addListener(_onScroll);
    _load();
    // The same SSE ping that lights the bell refreshes the open drawer.
    _realtimeSub = widget.realtime.events.listen((event) {
      if (event.type == 'notification') _load(silent: true);
    });
  }

  @override
  void dispose() {
    SocialNotifications.instance?.setDrawerOpen(false);
    _realtimeSub?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// Reaching the bottom pulls the next 20; the list runs all the way back
  /// to the member's oldest notification.
  void _onScroll() {
    if (!_scroll.hasClients || _loadingMore || !_hasMore) return;
    final position = _scroll.position;
    if (position.pixels >= position.maxScrollExtent - 400) {
      unawaited(_loadMore());
    }
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _error = null);
    try {
      final page = await widget.notifications.fetch();
      if (!mounted) return;
      final loaded = _items;
      if (silent && loaded != null) {
        // A live notice must slot in on top without resetting the pages,
        // the scroll position or the paging cursor.
        final known = loaded.map((n) => n.id).toSet();
        final fresh = page.items.where((n) => !known.contains(n.id)).toList();
        if (fresh.isEmpty) return;
        setState(() => _items = [...fresh, ...loaded]);
        unawaited(widget.notifications.markAllRead());
        unawaited(SocialNotifications.instance?.clearTray(fresh));
        return;
      }
      setState(() {
        _items = page.items;
        _lastId = page.lastId;
        _hasMore = page.hasMore;
        _error = null;
      });
      // Mark-read is fire-and-forget; the server state catches up.
      unawaited(widget.notifications.markAllRead());
      // The alerts are on screen now: their tray copies are stale, so drop
      // them the same way a swipe would.
      unawaited(SocialNotifications.instance?.clearTray(page.items));
    } catch (e) {
      if (!mounted || silent) return;
      if (_items == null) {
        setState(() => _error = 'Check your connection and try again.');
      } else {
        // A failed pull-to-refresh keeps the list already on screen.
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Could not refresh notifications.'),
        ));
      }
    }
  }

  /// Appends the next page. A failure keeps what is already on screen; the
  /// next scroll retries it.
  Future<void> _loadMore() async {
    final loaded = _items;
    if (loaded == null || _loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await widget.notifications.fetch(beforeId: _lastId);
      if (!mounted) return;
      setState(() {
        _items = [...loaded, ...page.items];
        if (page.lastId > 0) _lastId = page.lastId;
        _hasMore = page.hasMore;
        _loadingMore = false;
      });
      unawaited(widget.notifications.markAllRead());
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingMore = false);
    }
  }

  /// Routes a tapped row to the screen the notice is about.
  ///
  /// A comment notice lands ON the comment: the forum thread for a domain
  /// post, the full-screen comments for a feed post. A post like has no
  /// comment to land on, so it stops at the post itself.
  void _openNotification(AppNotification n) {
    final services = AppServices.current;
    switch (n.tapTarget) {
      case NotificationTarget.none:
        return; // user-management: site parity (the row links nowhere)
      case NotificationTarget.profile:
        Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => ProfileScreen(userId: n.fromUserId),
        ));
      case NotificationTarget.post:
        Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => PostDetailScreen(postId: n.contentId),
        ));
      case NotificationTarget.comments:
        if (services == null) return; // no session: nothing to open
        // The comments screen loads its own list, so it opens at once.
        Navigator.of(context).push(CommentsScreen.route(
          postId: n.contentId,
          social: services.social,
          apiBaseUrl: AppConfig.apiBaseUrl,
          highlightCommentId: n.commentId,
        ));
      case NotificationTarget.thread:
        if (services == null) return;
        // The thread screen loads its own OP + replies.
        Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => DomainThreadScreen(
            domains: services.domains,
            postId: n.contentId,
            highlightReplyId: n.hasComment ? n.commentId : null,
          ),
        ));
      case NotificationTarget.report:
        Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => TicketDetailScreen(ticketId: n.contentId),
        ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final unread = _items?.where((n) => !n.read).length ?? 0;
    if (widget.embedded) {
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 6, 10),
            child: Row(
              children: [
                Text(
                  'Notifications',
                  style: TextStyle(
                    color: palette.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (unread > 0) ...[
                  const SizedBox(width: 8),
                  _UnreadPill(count: unread),
                ],
                const Spacer(),
                IconButton(
                  icon: FaIcon(
                    FontAwesomeIcons.xmark,
                    size: 14,
                    color: palette.textSecondary,
                  ),
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: palette.divider),
          Expanded(child: _buildBody(palette)),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 52,
        titleSpacing: 0,
        scrolledUnderElevation: 0,
        title: Text(
          'Notifications',
          style: TextStyle(
            color: palette.textPrimary,
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [
          if (unread > 0)
            Padding(
              padding: const EdgeInsets.only(right: 14),
              child: _UnreadPill(count: unread),
            ),
        ],
      ),
      body: SafeArea(child: _buildBody(palette)),
    );
  }

  Widget _buildBody(EnclavdPalette palette) {
    if (_error != null) {
      return RefreshIndicator(
        color: palette.link,
        backgroundColor: palette.card,
        onRefresh: () => _load(),
        child: _centeredScrollable(
          AppEmptyState(
            icon: FontAwesomeIcons.triangleExclamation,
            title: 'Could not load notifications',
            message: _error,
            actionLabel: 'Try again',
            onAction: () => _load(),
            compact: true,
          ),
        ),
      );
    }
    final items = _items;
    if (items == null) {
      return ListView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 8, bottom: 16),
        itemCount: 6,
        itemBuilder: (_, __) => const _NotificationSkeleton(),
      );
    }
    if (items.isEmpty) {
      return RefreshIndicator(
        color: palette.link,
        backgroundColor: palette.card,
        onRefresh: () => _load(),
        child: _centeredScrollable(
          const AppEmptyState(
            icon: FontAwesomeIcons.solidBellSlash,
            title: 'No notifications yet',
            message:
                'Likes, comments, mentions and new followers will show up here.',
          ),
        ),
      );
    }
    final entries = _groupedEntries(items);
    final tail = _hasMore || _loadingMore ? 1 : 0;
    final footer = !_hasMore && items.length >= 20 ? 1 : 0;
    return RefreshIndicator(
      color: palette.link,
      backgroundColor: palette.card,
      onRefresh: () => _load(),
      child: ListView.builder(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 2, bottom: 20),
        // One extra slot while older pages remain, plus a quiet end marker
        // once the member has heard it all.
        itemCount: entries.length + tail + footer,
        itemBuilder: (context, index) {
          if (index < entries.length) {
            final entry = entries[index];
            if (entry is String) return _SectionHeader(label: entry);
            final n = entry as AppNotification;
            return _RowEntrance(
              key: ValueKey('notification-${n.id}'),
              index: index,
              child: _NotificationRow(
                notification: n,
                onTap: () => _openNotification(n),
              ),
            );
          }
          if (index == entries.length && tail == 1) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: _loadingMore
                    ? const AppSpinner(size: 16)
                    : const SizedBox(height: 20),
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.only(top: 18, bottom: 8),
            child: Center(
              child: Text(
                'No older notifications',
                style: TextStyle(
                  fontSize: 11.5,
                  color: palette.textSecondary,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// Flat list of day labels and rows so paging can append without a
  /// nested-list rebuild.
  List<Object> _groupedEntries(List<AppNotification> items) {
    final out = <Object>[];
    String? current;
    for (final n in items) {
      final label = _dayLabel(n.createdAt);
      if (label != current) {
        out.add(label);
        current = label;
      }
      out.add(n);
    }
    return out;
  }

  String _dayLabel(String dbUtc) {
    final time = parseDbTime(dbUtc)?.toLocal();
    if (time == null) return 'Earlier';
    final now = DateTime.now();
    final day = DateTime(time.year, time.month, time.day);
    final today = DateTime(now.year, now.month, now.day);
    final days = today.difference(day).inDays;
    if (days <= 0) return 'Today';
    if (days == 1) return 'Yesterday';
    if (days < 7) return 'This week';
    if (days < 30) return 'This month';
    return 'Earlier';
  }

  /// Centers a state inside a viewport-sized scroller so pull-to-refresh
  /// still works when there is nothing to scroll.
  Widget _centeredScrollable(Widget child) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(child: child),
          ),
        );
      },
    );
  }
}

class _UnreadPill extends StatelessWidget {
  const _UnreadPill({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: palette.link.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        count > 99 ? '99+ new' : '$count new',
        style: TextStyle(
          color: palette.link,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          color: context.enclavd.textSecondary,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.1,
        ),
      ),
    );
  }
}

class _NotificationRow extends StatelessWidget {
  const _NotificationRow({required this.notification, required this.onTap});

  final AppNotification notification;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final n = notification;
    final unread = !n.read;
    // Fixed accent colors step one tone darker on light so they keep
    // contrast on white cards.
    final light = Theme.of(context).brightness == Brightness.light;
    final (icon, iconColor, typeLabel) = switch (n.contentType) {
      'post-like' => (FontAwesomeIcons.solidHeart, palette.likeActive, 'Like'),
      'post-super-like' => (
          FontAwesomeIcons.fire,
          light ? const Color(0xFFEA580C) : const Color(0xFFFB923C),
          'Super like',
        ),
      'post-comment' => (
          FontAwesomeIcons.solidComment,
          palette.link,
          'Comment',
        ),
      'post-activity' => (
          FontAwesomeIcons.solidComments,
          light ? const Color(0xFF2563EB) : const Color(0xFF60A5FA),
          'Comment activity',
        ),
      'comment-reply' => (
          FontAwesomeIcons.reply,
          light ? const Color(0xFF2563EB) : const Color(0xFF60A5FA),
          'Reply',
        ),
      'comment-like' => (
          FontAwesomeIcons.solidHeart,
          palette.likeActive,
          'Comment like',
        ),
      'comment-mention' => (
          FontAwesomeIcons.at,
          light ? const Color(0xFF9333EA) : const Color(0xFFC084FC),
          'Mention',
        ),
      'follow' => (
          FontAwesomeIcons.userPlus,
          light ? const Color(0xFF059669) : const Color(0xFF34D399),
          'Follow',
        ),
      'user-management' => (
          FontAwesomeIcons.shieldHalved,
          light ? const Color(0xFFD97706) : const Color(0xFFFACC15),
          'Account',
        ),
      'warning' => (
          FontAwesomeIcons.triangleExclamation,
          light ? const Color(0xFFD97706) : const Color(0xFFFBBF24),
          'Warning',
        ),
      'announcement' => (
          FontAwesomeIcons.bullhorn,
          light ? const Color(0xFF2563EB) : const Color(0xFF60A5FA),
          'Announcement',
        ),
      'post-domain' => (
          FontAwesomeIcons.diagramProject,
          light ? const Color(0xFF2563EB) : const Color(0xFF60A5FA),
          'Domain post',
        ),
      'report-reply' => (
          FontAwesomeIcons.flag,
          light ? const Color(0xFFDC2626) : const Color(0xFFF87171),
          'Report reply',
        ),
      _ => (FontAwesomeIcons.solidBell, palette.textSecondary, 'Notification'),
    };
    final preview = _previewText(n);
    final imageUrl = n.previewImageUrl(AppConfig.apiBaseUrl);
    final hasPreview =
        n.isPostAttached && (preview.isNotEmpty || imageUrl != null);
    final tappable = n.tapTarget != NotificationTarget.none;
    final relative = _relative(n.createdAt);

    final content = Padding(
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          EnclavdAvatar(
            size: 40,
            url: n.avatarUrl(AppConfig.apiBaseUrl),
            rank: n.fromUserRank,
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // The type icon LEADS the message; the avatar stays
                    // bare (no corner badge). Full glyphs only.
                    Padding(
                      padding: const EdgeInsets.only(top: 1.5),
                      child: FaIcon(icon, size: 14, color: iconColor),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        n.message,
                        style: TextStyle(
                          color: unread
                              ? palette.textPrimary
                              : palette.textSecondary,
                          fontWeight:
                              unread ? FontWeight.w600 : FontWeight.w400,
                          fontSize: 14,
                          height: 1.35,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Padding(
                      padding: const EdgeInsets.only(top: 1.5),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (unread) ...[
                            Container(
                              width: 5,
                              height: 5,
                              decoration: BoxDecoration(
                                color: palette.link,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 5),
                          ],
                          Text(
                            relative,
                            style: TextStyle(
                              fontSize: 11,
                              color: palette.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (hasPreview) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: palette.cardSecondary,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (imageUrl != null) ...[
                          EnclavdImage(
                            imageUrl,
                            width: 44,
                            height: 44,
                            placeholderHeight: 44,
                            borderRadius: BorderRadius.circular(7),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: Text(
                            '"$preview"',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.textSecondary,
                              fontSize: 12,
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );

    final card = Material(
      color: unread ? palette.link.withValues(alpha: 0.09) : palette.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: unread ? palette.link.withValues(alpha: 0.28) : palette.border,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: tappable ? onTap : null, child: content),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: Semantics(
        container: true,
        button: tappable,
        onTap: tappable ? onTap : null,
        label: '${unread ? 'Unread. ' : ''}${n.message}. $relative. $typeLabel',
        child: ExcludeSemantics(child: card),
      ),
    );
  }

  String _previewText(AppNotification n) {
    return decodeHtmlEntities(n.postPreviewContent)
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  String _relative(String dbUtc) {
    final t = parseDbTime(dbUtc);
    if (t == null) return '';
    final diff = DateTime.now().toUtc().difference(t);
    if (diff.inSeconds < 60) return 'now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m';
    if (diff.inHours < 24) return '${diff.inHours}h';
    if (diff.inDays < 30) return '${diff.inDays}d';
    if (diff.inDays < 365) return '${diff.inDays ~/ 30}m';
    return '${diff.inDays ~/ 365}y';
  }
}

/// Fades and lifts each row in, so opening the drawer reads as a list
/// arriving instead of a screen swap. Reduced-motion platforms get the
/// final frame immediately.
class _RowEntrance extends StatefulWidget {
  const _RowEntrance({super.key, required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  State<_RowEntrance> createState() => _RowEntranceState();
}

class _RowEntranceState extends State<_RowEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    final delay = Duration(milliseconds: 28 * math.min(widget.index, 8));
    final total = AppMotion.normal + delay;
    final start = delay.inMilliseconds / total.inMilliseconds;
    _controller = AnimationController(vsync: this, duration: total)..forward();
    final curved = CurvedAnimation(
      parent: _controller,
      curve: Interval(start, 1, curve: AppMotion.enter),
    );
    _opacity = curved;
    _slide = Tween<Offset>(
      begin: const Offset(0, 0.05),
      end: Offset.zero,
    ).animate(curved);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (AppMotion.reduced(context)) return widget.child;
    return FadeTransition(
      opacity: _opacity,
      child: SlideTransition(position: _slide, child: widget.child),
    );
  }
}

/// Placeholder row shaped like the final card, so the list does not jump
/// when notifications land.
class _NotificationSkeleton extends StatelessWidget {
  const _NotificationSkeleton();

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: palette.card,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: palette.border),
        ),
        child: const Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ShimmerBox(width: 40, height: 40, shape: BoxShape.circle),
            SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      ShimmerBox(width: 14, height: 14, borderRadius: 4),
                      SizedBox(width: 7),
                      Expanded(
                        child: ShimmerBox(width: double.infinity, height: 13),
                      ),
                      SizedBox(width: 8),
                      ShimmerBox(width: 22, height: 10),
                    ],
                  ),
                  SizedBox(height: 9),
                  ShimmerBox(width: 150, height: 13),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
