import 'dart:async';
import 'dart:math' as math;

import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/material.dart';

import '../api/api_client.dart';
import '../api/auth_service.dart';
import '../api/messages_service.dart';
import '../config/app_config.dart';
import '../main.dart';
import '../services/analytics_service.dart';
import '../services/message_notifications.dart';
import '../services/realtime_service.dart';
import '../theme/enclavd_theme.dart';
import '../widgets/enclavd_avatar.dart';
import '../widgets/shimmer.dart';
import '../widgets/ui/app_empty_state.dart';
import '../widgets/ui/app_motion.dart';
import 'chat_screen.dart';

class MessagesScreen extends StatefulWidget {
  const MessagesScreen({
    super.key,
    this.messages,
    this.auth,
    this.myUserId,
    this.realtime,
  });

  /// Injected for tests; when null the screen builds its own AppServices.
  final MessagesService? messages;
  final AuthService? auth;
  final int? myUserId;
  final RealtimeService? realtime;

  /// Poll cadence for the inbox while it is visible (WS is primary).
  static const Duration pollInterval = Duration(seconds: 15);

  /// The sidecar caps rooms per client (REALTIME_MAX_ROOMS_PER_CLIENT).
  static const int maxJoinedRooms = 20;

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

/// Width at which the inbox becomes a list + thread master-detail.
const double _twoPaneWidth = 1000;

class _MessagesScreenState extends State<MessagesScreen> {
  MessagesService? _messages;
  RealtimeService? _realtime;
  int? _myUserId;

  final List<Conversation> _conversations = [];
  final Set<int> _joinedRooms = {};
  final TextEditingController _search = TextEditingController();
  String _query = '';
  bool _loading = true;
  bool _loadedOnce = false;
  String? _error;
  // Desktop master-detail: the conversation shown in the right pane.
  int? _selectedConversationId;
  Timer? _pollTimer;
  StreamSubscription<RealtimeEvent>? _realtimeSub;

  @override
  void initState() {
    super.initState();
    trackScreen('/messages');
    // Suppress message notifications while this screen is visible.
    MessageNotifications.instance?.setMessagesOpen(true);
    _init();
    _pollTimer =
        Timer.periodic(MessagesScreen.pollInterval, (_) => _silentRefresh());
  }

  @override
  void dispose() {
    MessageNotifications.instance?.setMessagesOpen(false);
    _pollTimer?.cancel();
    _realtimeSub?.cancel();
    _search.dispose();
    // Leave every room this screen joined (ChatScreen leaves its own on pop).
    for (final conversationId in _joinedRooms) {
      _realtime?.leave(conversationId);
    }
    super.dispose();
  }

  /// Client-side filter over the loaded inbox (searching users in the
  /// conversation list). Names are matched case-insensitively.
  List<Conversation> get _visibleConversations {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _conversations;
    return [
      for (final c in _conversations)
        if (c.participantName.toLowerCase().contains(q)) c,
    ];
  }

  Future<void> _init() async {
    AppServices? services;
    if (widget.messages == null) {
      services = await AppServices.create();
      if (!mounted) return;
    }
    final messages = widget.messages ?? services!.messages;
    final auth = widget.auth ?? services!.auth;
    final realtime = widget.realtime ?? services!.realtime;

    var myUserId = widget.myUserId;
    if (myUserId == null) {
      try {
        myUserId = (await auth.me())?.id;
      } catch (_) {
        // A null id only disables the sent/received split in pushed threads.
      }
    }
    if (!mounted) return;
    _messages = messages;
    _realtime = realtime;
    _myUserId = myUserId;
    _realtimeSub = realtime.events.listen(_onRealtime);
    _loadConversations();
  }

  void _onRealtime(RealtimeEvent event) {
    if (event.type != 'message' && event.type != 'conversation_update') {
      return;
    }
    _silentRefresh();
  }

  Future<void> _loadConversations() async {
    final messages = _messages;
    if (messages == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final conversations = await messages.conversations();
      if (!mounted) return;
      setState(() {
        _conversations
          ..clear()
          ..addAll(conversations);
        _loading = false;
        _loadedOnce = true;
      });
      _joinRooms(conversations);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadedOnce = true;
        _error = e.status == 401
            ? 'Session expired. Please log in again.'
            : e.message;
      });
      if (e.status == 401) {
        final services = await AppServices.create();
        await services.apiClient.clearSession();
        if (mounted) {
          Navigator.of(context).pushNamedAndRemoveUntil('/login', (_) => false);
        }
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadedOnce = true;
        _error = 'Failed to load conversations.';
      });
    }
  }

  Future<void> _silentRefresh() async {
    final messages = _messages;
    if (messages == null || !_loadedOnce) return;
    try {
      final conversations = await messages.conversations();
      if (!mounted) return;
      final changed = conversations.length != _conversations.length ||
          !_samePreviews(conversations);
      if (!changed) return;
      setState(() {
        _conversations
          ..clear()
          ..addAll(conversations);
      });
      _joinRooms(conversations);
    } catch (_) {
      // Silent.
    }
  }

  void _joinRooms(List<Conversation> conversations) {
    final realtime = _realtime;
    if (realtime == null) return;
    for (final conversation in conversations) {
      if (_joinedRooms.length >= MessagesScreen.maxJoinedRooms) break;
      if (_joinedRooms.add(conversation.id)) {
        realtime.join(conversation.id);
      }
    }
  }

  bool _samePreviews(List<Conversation> fresh) {
    for (var i = 0; i < fresh.length; i++) {
      if (i >= _conversations.length) return false;
      final a = fresh[i];
      final b = _conversations[i];
      if (a.id != b.id ||
          a.lastMessage != b.lastMessage ||
          a.unreadCount != b.unreadCount ||
          a.updatedAt != b.updatedAt ||
          a.isOnline != b.isOnline) {
        return false;
      }
    }
    return true;
  }

  Future<void> _openConversation(Conversation conversation) async {
    final myUserId = _myUserId;
    final messages = _messages;
    final realtime = _realtime;
    if (myUserId == null || messages == null || realtime == null) return;
    if (MediaQuery.sizeOf(context).width >= _twoPaneWidth) {
      setState(() => _selectedConversationId = conversation.id);
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChatScreen(
          conversationId: conversation.id,
          myUserId: myUserId,
          messages: messages,
          realtime: realtime,
          participantId: conversation.participantId,
          participantName: conversation.participantName,
          participantAvatar: conversation.participantAvatar,
          participantRank: conversation.participantRank,
          participantIsOnline: conversation.isOnline,
        ),
      ),
    );
    // Previews / unread counts changed while chatting; refresh.
    if (mounted) _loadConversations();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final unreadTotal =
        _conversations.fold<int>(0, (sum, c) => sum + c.unreadCount);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Messages',
          style: TextStyle(
            color: palette.textPrimary,
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [
          if (unreadTotal > 0)
            Padding(
              padding: const EdgeInsets.only(right: 14),
              child: _UnreadPill(count: unreadTotal),
            ),
        ],
      ),
      body: SafeArea(
        // Gesture-nav phones draw under the system bar; keep the last row reachable.
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= _twoPaneWidth;
            final list = Column(
              children: [
                if (_conversations.isNotEmpty && _loadedOnce)
                  _buildSearchField(),
                Expanded(child: _buildBody()),
              ],
            );
            if (!wide) {
              return Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: list,
                ),
              );
            }
            return Row(
              children: [
                SizedBox(width: 340, child: list),
                VerticalDivider(width: 1, color: palette.divider),
                Expanded(child: _buildChatPane()),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildChatPane() {
    final palette = context.enclavd;
    final id = _selectedConversationId;
    Conversation? conversation;
    if (id != null) {
      for (final c in _conversations) {
        if (c.id == id) {
          conversation = c;
          break;
        }
      }
    }
    final myUserId = _myUserId;
    final messages = _messages;
    final realtime = _realtime;
    if (conversation == null ||
        myUserId == null ||
        messages == null ||
        realtime == null) {
      return _buildChatPlaceholder(palette);
    }
    return ChatScreen(
      key: ValueKey('chat-pane-${conversation.id}'),
      conversationId: conversation.id,
      myUserId: myUserId,
      messages: messages,
      realtime: realtime,
      participantId: conversation.participantId,
      participantName: conversation.participantName,
      participantAvatar: conversation.participantAvatar,
      participantRank: conversation.participantRank,
      participantIsOnline: conversation.isOnline,
      embedded: true,
    );
  }

  Widget _buildChatPlaceholder(EnclavdPalette palette) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FaIcon(
            FontAwesomeIcons.comments,
            size: 26,
            color: palette.textSecondary.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 12),
          Text(
            'Pick a conversation',
            style: TextStyle(
              color: palette.textSecondary,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchField() {
    final palette = context.enclavd;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: TextField(
        key: const ValueKey('conversation-search'),
        controller: _search,
        onChanged: (value) => setState(() => _query = value),
        textInputAction: TextInputAction.search,
        style: TextStyle(color: palette.textPrimary, fontSize: 14),
        decoration: InputDecoration(
          hintText: 'Search conversations',
          hintStyle:
              TextStyle(color: palette.textSecondary.withValues(alpha: 0.7)),
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          prefixIcon: SizedBox(
            width: 42,
            child: Center(
              child: FaIcon(
                FontAwesomeIcons.magnifyingGlass,
                size: 14,
                color: palette.textSecondary,
              ),
            ),
          ),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  icon: FaIcon(
                    FontAwesomeIcons.circleXmark,
                    size: 15,
                    color: palette.textSecondary,
                  ),
                  onPressed: () {
                    _search.clear();
                    setState(() => _query = '');
                  },
                ),
          filled: true,
          fillColor: palette.card,
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: palette.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: palette.link, width: 2),
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    final palette = context.enclavd;
    if (_loading && !_loadedOnce) {
      return ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 4, bottom: 16),
        itemCount: 6,
        itemBuilder: (_, __) => const _ConversationRowSkeleton(),
      );
    }
    if (_error != null && _conversations.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadConversations,
        color: palette.link,
        backgroundColor: palette.card,
        child: _centeredScrollable(
          AppEmptyState(
            icon: FontAwesomeIcons.triangleExclamation,
            title: 'Could not load conversations',
            message: _error,
            actionLabel: 'Try again',
            onAction: _loadConversations,
            compact: true,
          ),
        ),
      );
    }
    if (_conversations.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadConversations,
        color: palette.link,
        backgroundColor: palette.card,
        child: _centeredScrollable(
          const AppEmptyState(
            icon: FontAwesomeIcons.solidCommentDots,
            title: 'No conversations yet',
            message: 'Open a member\u2019s profile and tap Message to start a '
                'conversation.',
          ),
        ),
      );
    }
    final visible = _visibleConversations;
    if (visible.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadConversations,
        color: palette.link,
        backgroundColor: palette.card,
        child: _centeredScrollable(
          const AppEmptyState(
            icon: FontAwesomeIcons.magnifyingGlass,
            title: 'No conversations found',
            message: 'Try a different name.',
            compact: true,
          ),
        ),
      );
    }
    final entries = _groupedEntries(visible);
    return RefreshIndicator(
      onRefresh: _loadConversations,
      color: palette.link,
      backgroundColor: palette.card,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 2, bottom: 24),
        itemCount: entries.length,
        itemBuilder: (context, index) {
          final entry = entries[index];
          if (entry is String) {
            return _SectionHeader(label: entry);
          }
          final conversation = entry as Conversation;
          return _ConversationEntrance(
            index: index,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
              child: _ConversationRow(
                key: ValueKey(conversation.id),
                conversation: conversation,
                onTap: () => _openConversation(conversation),
              ),
            ),
          );
        },
      ),
    );
  }

  /// Day-grouped inbox entries: `String` section labels and `Conversation`s.
  List<Object> _groupedEntries(List<Conversation> conversations) {
    final out = <Object>[];
    String? current;
    for (final conversation in conversations) {
      final label = _dayLabel(conversation.updatedAt);
      if (label != current) {
        out.add(label);
        current = label;
      }
      out.add(conversation);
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
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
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

class _ConversationRow extends StatelessWidget {
  const _ConversationRow({
    super.key,
    required this.conversation,
    required this.onTap,
  });

  final Conversation conversation;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final unread = conversation.unreadCount;
    final preview = conversation.lastMessage.isEmpty
        ? 'No messages yet'
        : conversation.lastMessage;
    final time = relativeTime(conversation.updatedAt);
    final semantics = [
      conversation.participantName,
      if (unread > 0) '$unread unread',
      preview,
      if (time.isNotEmpty) time,
    ].join('. ');

    return Semantics(
      button: true,
      label: semantics,
      child: ExcludeSemantics(
        child: Material(
          color:
              unread > 0 ? palette.link.withValues(alpha: 0.06) : palette.card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(
              color: unread > 0
                  ? palette.link.withValues(alpha: 0.24)
                  : palette.border,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                children: [
                  _PresenceAvatar(
                    url: resolveAvatarUrl(
                      AppConfig.apiBaseUrl,
                      conversation.participantAvatar,
                    ),
                    rank: conversation.participantRank,
                    online: conversation.isOnline,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                conversation.participantName,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: palette.textPrimary,
                                  fontSize: 14.5,
                                  fontWeight: unread > 0
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                ),
                              ),
                            ),
                            if (time.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Text(
                                time,
                                style: TextStyle(
                                  color: palette.textSecondary,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                preview,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: unread > 0
                                      ? palette.textPrimary
                                          .withValues(alpha: 0.82)
                                      : palette.textSecondary,
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                            if (unread > 0) ...[
                              const SizedBox(width: 10),
                              _UnreadBadge(count: unread),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _UnreadBadge extends StatelessWidget {
  const _UnreadBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    return Container(
      constraints: const BoxConstraints(minWidth: 19),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: palette.link,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        textAlign: TextAlign.center,
        style: TextStyle(
          color: palette.background,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _PresenceAvatar extends StatelessWidget {
  const _PresenceAvatar({
    required this.url,
    required this.rank,
    required this.online,
  });

  final String url;
  final String? rank;
  final bool online;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    return SizedBox(
      width: 44,
      height: 44,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          EnclavdAvatar(size: 44, url: url, rank: rank),
          if (online)
            Positioned(
              right: -1,
              bottom: -1,
              child: Container(
                width: 13,
                height: 13,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF22C55E),
                  border: Border.all(color: palette.background, width: 2.5),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ConversationRowSkeleton extends StatelessWidget {
  const _ConversationRowSkeleton();

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          color: palette.card,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: palette.border),
        ),
        child: const Row(
          children: [
            ShimmerBox(width: 44, height: 44, shape: BoxShape.circle),
            SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ShimmerBox(width: 128, height: 13),
                  SizedBox(height: 8),
                  ShimmerBox(width: 210, height: 11),
                ],
              ),
            ),
            SizedBox(width: 12),
            ShimmerBox(width: 28, height: 10),
          ],
        ),
      ),
    );
  }
}

/// Fades and lifts each row in, so opening the inbox reads as a list
/// arriving instead of a screen swap. Reduced-motion platforms get the
/// final frame immediately.
class _ConversationEntrance extends StatefulWidget {
  const _ConversationEntrance({required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  State<_ConversationEntrance> createState() => _ConversationEntranceState();
}

class _ConversationEntranceState extends State<_ConversationEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    final delay = Duration(milliseconds: 26 * math.min(widget.index, 8));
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
