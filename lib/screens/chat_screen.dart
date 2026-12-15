import 'dart:async';
import 'dart:math' as math;

import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/api_client.dart';
import '../api/messages_service.dart';
import '../config/app_config.dart';
import '../main.dart';
import '../services/analytics_service.dart';
import '../services/message_notifications.dart';
import '../services/realtime_service.dart';
import '../theme/enclavd_theme.dart';
import '../widgets/enclavd_avatar.dart';
import '../widgets/shimmer.dart';
import '../widgets/ui/app_button.dart';
import '../widgets/ui/app_empty_state.dart';
import '../widgets/ui/app_loading.dart';
import '../widgets/ui/app_motion.dart';
import '../widgets/content_actions_sheet.dart';
import '../widgets/ui/app_sheet.dart';
import 'login_screen.dart';
import 'profile_screen.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.conversationId,
    required this.myUserId,
    required this.messages,
    required this.realtime,
    this.participantId,
    this.participantName = '',
    this.participantAvatar,
    this.participantRank,
    this.participantIsOnline = false,
    this.embedded = false,
  });

  final int conversationId;
  final int myUserId;
  final MessagesService messages;
  final RealtimeService realtime;

  /// The other member; header tap opens their profile.
  final int? participantId;
  final String participantName;
  final String? participantAvatar; // root-relative path

  /// Rank of the other member; the header ring uses its avatar_border shade
  /// ('Blocked' for deactivated accounts).
  final String? participantRank;
  final bool participantIsOnline;

  /// Rendered inside another screen (desktop master-detail): no Scaffold,
  /// no app bar, just a header row and the thread.
  final bool embedded;

  /// Reconcile/fallback cadence while the thread is open (WS is primary).
  static const Duration pollInterval = Duration(seconds: 15);

  /// History window size (site parity: 30 per page).
  static const int windowSize = 30;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final List<ChatMessage> _messages = [];
  final Set<int> _visibleTimes = {};
  final _input = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  bool _showJump = false;

  /// Message being quoted in the composer (null = normal compose).
  ChatMessage? _replyTo;

  bool _loading = true;
  String? _error;
  bool _sending = false;
  Timer? _pollTimer;
  Timer? _sweepTimer;
  StreamSubscription<RealtimeEvent>? _realtimeSub;

  int _maxInboundId = 0;

  // History paging: the thread opens on the newest window; older pages
  // load when the reader scrolls to the top.
  bool _hasMore = false;
  bool _loadingOlder = false;
  int? _oldestId;

  // Block state vs the other participant (either side blocks => frozen).
  bool _blockedByMe = false;
  bool _blockedByThem = false;
  bool _busyBlock = false;

  bool _typingPingSent = false;
  Timer? _typingStopTimer;

  bool _otherTyping = false;

  bool get _blocked => _blockedByMe || _blockedByThem;

  @override
  void initState() {
    super.initState();
    trackScreen('/chat');
    // Reading a thread counts as the messages screen being open.
    MessageNotifications.instance?.setMessagesOpen(true);
    _load();
    _pollTimer = Timer.periodic(ChatScreen.pollInterval, (_) => _poll());
    // Web parity: the del-all option dies with its 15-minute window, so
    // an expanded fresh bubble loses the button once the window lapses.
    _sweepTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      _sweepExpiredDeletes();
    });
    _realtimeSub = widget.realtime.events.listen(_onRealtime);
    widget.realtime.join(widget.conversationId);
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    MessageNotifications.instance?.setMessagesOpen(false);
    _pollTimer?.cancel();
    _sweepTimer?.cancel();
    _typingStopTimer?.cancel();
    _realtimeSub?.cancel();
    // The site's blur handler stops the ping on leaving.
    if (_typingPingSent) {
      widget.realtime.sendTyping(widget.conversationId, false);
    }
    widget.realtime.leave(widget.conversationId);
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Shows the jump-back control once the reader is far from the newest
  /// message. The list is reversed, so offset 0 is the bottom of the thread.
  void _onScroll() {
    if (!_scroll.hasClients) return;
    final show = _scroll.offset > 300;
    if (show != _showJump && mounted) {
      setState(() => _showJump = show);
    }
  }

  void _jumpToLatest() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: AppMotion.normal,
      curve: AppMotion.emphasized,
    );
  }

  void _onRealtime(RealtimeEvent event) {
    if (event.conversationId != widget.conversationId) return;
    switch (event.type) {
      case 'message':
        _onLiveMessage(event);
      case 'read':
        _onLiveRead(event);
      case 'typing':
        final typing = event.isTyping;
        if (mounted && typing != _otherTyping) {
          setState(() => _otherTyping = typing);
        }
      case 'message_deleted':
        _onLiveDeleted(event);
      case 'conversation_blocked':
        _onLiveBlocked(event);
      case 'message_reaction':
        _onLiveReaction(event);
    }
  }

  void _onLiveMessage(RealtimeEvent event) {
    final messageId = event.messageId;
    final senderId = event.senderId;
    if (messageId == null ||
        messageId <= 0 ||
        senderId == null ||
        senderId == widget.myUserId) {
      return;
    }
    if (_messages.any((m) => m.id == messageId)) return; // dedupe
    final live = ChatMessage(
      id: messageId,
      conversationId: widget.conversationId,
      senderId: senderId,
      senderName: '',
      message: event.message,
      isRead: null,
      createdAt: event.data['timestamp'] as String? ?? _nowDbString(),
    );
    if (!mounted) return;
    // Merge BEFORE clearing: an inline merge in the cascade reads the
    // cleared list and drops the whole thread.
    final merged = _merge([live]);
    setState(() {
      _messages
        ..clear()
        ..addAll(merged);
    });
    // Our inbox badge clears server-side only via mark_read.
    _markReadIfNeeded([live]);
  }

  // Someone reacted (or removed a reaction) elsewhere. The event carries
  // the whole aggregate, so replace just that message in place.
  void _onLiveReaction(RealtimeEvent event) {
    final messageId = event.messageId;
    if (messageId == null || messageId <= 0) return;
    final raw = event.data['reactions'];
    if (raw is! List) return;
    final reactions = [
      for (final r in raw)
        if (r is Map<String, dynamic>) MessageReaction.fromJson(r),
    ];
    final index = _messages.indexWhere((m) => m.id == messageId);
    if (index < 0 || !mounted) return;
    setState(() {
      _messages[index] = _messages[index].withReactions(reactions);
    });
  }

  // The other participant deleted a message for everyone: swap the
  // bubble for the tombstone. (The actor's own sockets are excluded from
  // the fan-out, so this only ever touches inbound messages here.)
  void _onLiveDeleted(RealtimeEvent event) {
    final messageId = event.messageId;
    if (messageId == null || messageId <= 0) return;
    final index = _messages.indexWhere((m) => m.id == messageId);
    if (index < 0 || !mounted) return;
    final m = _messages[index];
    setState(() {
      _messages[index] = ChatMessage(
        id: m.id,
        conversationId: m.conversationId,
        senderId: m.senderId,
        senderName: m.senderName,
        message: '',
        isRead: true,
        deletedForEveryone: true,
        createdAt: m.createdAt,
      );
    });
  }

  // Block state flipped on the other side (the blocker's own UI already
  // updated from its request response; the fan-out excludes the actor).
  void _onLiveBlocked(RealtimeEvent event) {
    final actorId = event.actorId;
    if (actorId == null || actorId == widget.myUserId) return;
    if (!mounted) return;
    setState(() => _blockedByThem = event.blocked);
  }

  void _onLiveRead(RealtimeEvent event) {
    final readerId = event.readerId;
    if (readerId == null || readerId == widget.myUserId) return;
    if (!_messages.any((m) => m.isFrom(widget.myUserId) && m.isRead != true)) {
      return;
    }
    if (!mounted) return;
    setState(() {
      for (var i = 0; i < _messages.length; i++) {
        final m = _messages[i];
        if (m.isFrom(widget.myUserId) && m.isRead != true) {
          _messages[i] = ChatMessage(
            id: m.id,
            conversationId: m.conversationId,
            senderId: m.senderId,
            senderName: m.senderName,
            message: m.message,
            isRead: true,
            deletedForEveryone: m.deletedForEveryone,
            createdAt: m.createdAt,
            reactions: m.reactions,
          );
        }
      }
    });
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.messages.messages(widget.conversationId);
      if (!mounted) return;
      setState(() {
        _messages
          ..clear()
          ..addAll(page.messages);
        _hasMore = page.hasMore;
        _oldestId = page.messages.isEmpty ? null : page.messages.first.id;
        _blockedByMe = page.blockedByMe;
        _blockedByThem = page.blockedByThem;
        _loading = false;
      });
      _markReadIfNeeded(page.messages);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.status == 403
            ? 'You are not part of this conversation.'
            : e.message;
      });
      if (e.status == 401) {
        // Session died; back to login like every other screen.
        final services = await AppServices.create();
        await services.apiClient.clearSession();
        if (mounted) {
          Navigator.of(context)
              .pushNamedAndRemoveUntil(LoginScreen.routeName, (_) => false);
        }
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Failed to load messages.';
      });
    }
  }

  List<ChatMessage> _merge(List<ChatMessage> fresh) {
    final byId = <int, ChatMessage>{for (final m in fresh) m.id: m};
    final merged = [..._messages];
    for (var i = 0; i < merged.length; i++) {
      final replacement = byId[merged[i].id];
      if (replacement != null) merged[i] = replacement;
    }
    final known = merged.map((m) => m.id).toSet();
    merged.addAll(fresh.where((m) => !known.contains(m.id)));
    merged.sort((a, b) => a.id.compareTo(b.id));
    return merged;
  }

  Future<void> _poll() async {
    try {
      final page = await widget.messages.messages(widget.conversationId);
      if (!mounted) return;
      final countBefore = _messages.length;
      final merged = _merge(page.messages);
      final flagsChanged = page.blockedByMe != _blockedByMe ||
          page.blockedByThem != _blockedByThem;
      if (merged.length == countBefore &&
          !_receiptsChanged(merged) &&
          !_reactionsChanged(merged) &&
          !flagsChanged) {
        return;
      }
      setState(() {
        _messages
          ..clear()
          ..addAll(merged);
        _blockedByMe = page.blockedByMe;
        _blockedByThem = page.blockedByThem;
      });
      // Older-page state is owned by the load/load-older cursors; the
      // poll only reconciles the newest window and receipts.
      if (merged.length > countBefore) _markReadIfNeeded(page.messages);
    } catch (_) {
      // Silent.
    }
  }

  // One older window (before the oldest loaded id), appended at the top
  // of the thread. Reverse list: the top IS the oldest end.
  Future<void> _loadOlder() async {
    if (_loadingOlder || !_hasMore) return;
    final beforeId = _oldestId;
    if (beforeId == null) return;
    setState(() => _loadingOlder = true);
    try {
      final page = await widget.messages.messages(
        widget.conversationId,
        beforeId: beforeId,
      );
      if (!mounted) return;
      setState(() {
        if (page.messages.isEmpty) {
          _hasMore = false;
        } else {
          _messages.insertAll(0, page.messages); // older ids sort first
          _oldestId = page.messages.first.id;
          _hasMore = page.hasMore;
        }
        _loadingOlder = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingOlder = false);
    }
  }

  bool _receiptsChanged(List<ChatMessage> merged) {
    if (merged.length != _messages.length) return true;
    for (var i = 0; i < merged.length; i++) {
      if (merged[i].isRead != _messages[i].isRead) return true;
      if (merged[i].deletedForEveryone != _messages[i].deletedForEveryone) {
        return true;
      }
    }
    return false;
  }

  bool _reactionsChanged(List<ChatMessage> fresh) {
    for (final m in fresh) {
      ChatMessage? old;
      for (final x in _messages) {
        if (x.id == m.id) {
          old = x;
          break;
        }
      }
      if (old == null) return true;
      if (old.reactions.length != m.reactions.length) return true;
      for (var i = 0; i < m.reactions.length; i++) {
        final a = old.reactions[i];
        final b = m.reactions[i];
        if (a.emoji != b.emoji || a.count != b.count || a.mine != b.mine) {
          return true;
        }
      }
    }
    return false;
  }

  void _markReadIfNeeded(List<ChatMessage> history) {
    final newInbound = history
        .where((m) => m.senderId != widget.myUserId && m.id > _maxInboundId);
    if (newInbound.isEmpty) return;
    _maxInboundId =
        newInbound.fold<int>(_maxInboundId, (m, x) => x.id > m ? x.id : m);
    widget.messages.markRead(widget.conversationId).catchError((_) {});
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending || _blocked) return;
    final replyTo = _replyTo;
    // Replies travel as a readable envelope (the api stores plain text);
    // the renderer parses the marker back into a quote card.
    final payload = replyTo == null ? text : _encodeReply(replyTo, text);
    _input.clear();
    _stopTypingPing(); // sending, no longer typing
    setState(() => _sending = true);
    try {
      final messageId =
          await widget.messages.send(widget.conversationId, payload);
      trackEvent('message_sent', props: {'is_reply': replyTo != null});
      if (!mounted) return;
      // Server-authoritative append; the next poll replaces it with the DB row.
      final sent = ChatMessage(
        id: messageId,
        conversationId: widget.conversationId,
        senderId: widget.myUserId,
        senderName: '',
        message: payload,
        isRead: false,
        createdAt: _nowDbString(),
      );
      // Same merge-before-clear rule as _onLiveMessage.
      final merged = _merge([sent]);
      setState(() {
        _messages
          ..clear()
          ..addAll(merged);
        _replyTo = null;
        _sending = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      _input.text = text; // restore, like the site's send failure path
      setState(() {
        _replyTo = replyTo;
        _sending = false;
      });
      _toast(e.message);
    } catch (_) {
      if (!mounted) return;
      _input.text = text;
      setState(() {
        _replyTo = replyTo;
        _sending = false;
      });
      _toast('Could not send the message. Please try again.');
    }
  }

  /// Human-readable reply envelope understood by the Android renderer and
  /// readable as a normal quote on the website. Media has no reply target,
  /// so this stays inside the plain-text message column.
  String _encodeReply(ChatMessage target, String body) {
    final raw = _MessageContent.parse(target.message).body.trim();
    if (raw.isEmpty) return body;
    final quote = raw.length <= 320 ? raw : '${raw.substring(0, 320)}…';
    final author = target.isFrom(widget.myUserId)
        ? 'You'
        : (target.senderName.isNotEmpty
            ? target.senderName
            : widget.participantName);
    final quoted = quote.split('\n').map((line) => '▎ $line').join('\n');
    return '↪ $author\n$quoted\n\n$body';
  }

  void _startReply(ChatMessage message) {
    if (message.deletedForEveryone) return;
    HapticFeedback.lightImpact();
    setState(() => _replyTo = message);
    _focus.requestFocus();
  }

  void _cancelReply() {
    if (_replyTo == null) return;
    setState(() => _replyTo = null);
  }

  // ── Delete for me / for everyone ───────────────────────────────────
  // Both scopes confirm in a dialog first (web parity); nothing hits
  // the api until the user confirms.
  Future<void> _deleteMessage(ChatMessage message, String scope) async {
    final ok = scope == 'everyone'
        ? await _confirm(
            'Delete for everyone?',
            'This removes the message for both of you. This cannot be undone.',
            confirmLabel: 'Delete',
            destructive: true,
          )
        : await _confirm(
            'Delete for me?',
            'This hides the message from your view only. The other person can still see it.',
            confirmLabel: 'Delete',
            destructive: true,
          );
    if (ok != true || !mounted) return;
    try {
      await widget.messages.deleteMessage(message.id, scope: scope);
    } on ApiException catch (e) {
      if (mounted) _toast(e.message);
      return;
    } catch (_) {
      if (mounted) _toast('Could not delete the message. Please try again.');
      return;
    }
    if (!mounted) return;
    setState(() {
      final index = _messages.indexWhere((m) => m.id == message.id);
      if (index < 0) return;
      if (scope == 'everyone') {
        // The server keeps a tombstone; mirror it in place.
        _messages[index] = ChatMessage(
          id: message.id,
          conversationId: message.conversationId,
          senderId: message.senderId,
          senderName: message.senderName,
          message: '',
          isRead: true,
          deletedForEveryone: true,
          createdAt: message.createdAt,
        );
      } else {
        _messages.removeAt(index);
      }
    });
  }

  // Del-for-everyone rides along only while the 15-minute window is
  // open (the server enforces the same limit on the api).
  bool _canDeleteEveryone(ChatMessage message) {
    if (!message.isFrom(widget.myUserId) || message.deletedForEveryone) {
      return false;
    }
    final created = parseDbTime(message.createdAt);
    return created != null &&
        DateTime.now().toUtc().difference(created) <=
            const Duration(minutes: 15);
  }

  // Rebuild when an expanded fresh bubble's del-all window lapses so
  // the option disappears without waiting for the next poll.
  void _sweepExpiredDeletes() {
    if (!mounted || _visibleTimes.isEmpty) return;
    final now = DateTime.now().toUtc();
    for (final m in _messages) {
      if (!_visibleTimes.contains(m.id) ||
          !m.isFrom(widget.myUserId) ||
          m.deletedForEveryone) {
        continue;
      }
      final created = parseDbTime(m.createdAt);
      if (created != null &&
          now.difference(created) > const Duration(minutes: 15)) {
        setState(() {});
        return;
      }
    }
  }

  // ── Block / unblock ───────────────────────────────────────────────
  Future<void> _toggleBlock() async {
    if (_busyBlock) return;
    final name =
        widget.participantName.isEmpty ? 'this user' : widget.participantName;
    final blocking = !_blockedByMe;
    final ok = await _confirm(
      blocking ? 'Block $name?' : 'Unblock $name?',
      blocking
          ? 'They will not be able to send you messages until you unblock.'
          : 'Messages will work again once unblocked.',
    );
    if (ok != true || !mounted) return;
    setState(() => _busyBlock = true);
    try {
      if (blocking) {
        await widget.messages.block(widget.conversationId);
      } else {
        await widget.messages.unblock(widget.conversationId);
      }
      if (!mounted) return;
      setState(() {
        _blockedByMe = blocking;
        _busyBlock = false;
      });
      if (blocking) {
        _toast('$name is blocked');
      } else {
        _toast('$name is unblocked');
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _busyBlock = false);
      _toast(e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busyBlock = false);
      _toast('Could not ${blocking ? 'block' : 'unblock'} $name.');
    }
  }

  // ── Reply / forward / copy / react ────────────────────────────────
  Future<void> _showMessageActions(ChatMessage message) async {
    if (message.deletedForEveryone) return;
    HapticFeedback.mediumImpact();
    final content = _MessageContent.parse(message.message);
    final selected = await showAppSheet<String>(
      context: context,
      builder: (_) => _MessageActionSheet(
        message: message,
        preview: content.body,
        isMine: message.isFrom(widget.myUserId),
        canDeleteEveryone: _canDeleteEveryone(message),
      ),
    );
    if (!mounted || selected == null) return;
    if (selected.startsWith('react:')) {
      await _react(message, selected.substring('react:'.length));
      return;
    }
    switch (selected) {
      case 'reply':
        _startReply(message);
      case 'copy':
        final text = _MessageContent.parse(message.message).body;
        await Clipboard.setData(ClipboardData(text: text));
        if (mounted) _toast('Copied to clipboard');
      case 'forward':
        await _forward(message);
      case 'delete-me':
        await _deleteMessage(message, 'me');
      case 'delete-everyone':
        await _deleteMessage(message, 'everyone');
      case 'report':
        final reports = AppServices.current?.reports;
        if (reports == null) {
          _toast('Reporting is unavailable right now.');
          return;
        }
        final sent = await showReportContentSheet(
          context,
          reports: reports,
          contentType: 'message',
          contentId: message.id,
          reportedUserId: message.senderId,
          snippet: _MessageContent.parse(message.message).body,
          title: 'Report message',
        );
        if (sent && mounted) _toast('Report submitted. Thank you.');
    }
  }

  Future<void> _react(ChatMessage message, String emoji) async {
    HapticFeedback.selectionClick();
    try {
      final reactions = await widget.messages.react(message.id, emoji);
      if (!mounted) return;
      final index = _messages.indexWhere((m) => m.id == message.id);
      if (index < 0) return;
      setState(() {
        _messages[index] = _messages[index].withReactions(reactions);
      });
    } on ApiException catch (e) {
      if (mounted) _toast(e.message);
    } catch (_) {
      if (mounted) _toast('Could not update the reaction.');
    }
  }

  Future<void> _forward(ChatMessage message) async {
    final body = _MessageContent.parse(message.message).body.trim();
    if (body.isEmpty) return;
    final target = await showAppSheet<String>(
      context: context,
      title: 'Forward to',
      subtitle: 'Pick a conversation',
      heightFactor: 0.72,
      builder: (_) => _ForwardPicker(
        messages: widget.messages,
        currentConversationId: widget.conversationId,
        payload: '↗ Forwarded\n\n$body',
      ),
    );
    if (!mounted || target == null) return;
    _toast('Forwarded to $target');
  }

  Future<bool?> _confirm(String title, String body,
      {String confirmLabel = 'OK', bool destructive = false}) {
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: context.enclavd.card,
        title:
            Text(title, style: TextStyle(color: context.enclavd.textPrimary)),
        content:
            Text(body, style: TextStyle(color: context.enclavd.textSecondary)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('Cancel',
                style: TextStyle(color: context.enclavd.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(confirmLabel,
                style: TextStyle(
                    color: destructive
                        ? const Color(0xFFF87171)
                        : context.enclavd.link)),
          ),
        ],
      ),
    );
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _openParticipant() {
    final id = widget.participantId;
    if (id == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ProfileScreen(userId: id)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final blocked = _blocked;
    final header = _ChatHeader(
      name: widget.participantName.isEmpty
          ? 'Conversation'
          : widget.participantName,
      avatar: widget.participantAvatar,
      rank: widget.participantRank,
      online: widget.participantIsOnline,
      blocked: blocked,
      onTap: widget.participantId == null ? null : _openParticipant,
    );
    final blockButton = IconButton(
      key: const ValueKey('block-button'),
      tooltip: _blockedByMe ? 'Unblock user' : 'Block user',
      onPressed: _busyBlock ? null : _toggleBlock,
      style: IconButton.styleFrom(
        backgroundColor: palette.card,
        foregroundColor: _blockedByMe ? palette.error : palette.textSecondary,
        side: BorderSide(color: palette.border),
        padding: EdgeInsets.zero,
        minimumSize: const Size(38, 38),
        shape: const CircleBorder(),
      ),
      icon: FaIcon(
        _blockedByMe ? FontAwesomeIcons.userCheck : FontAwesomeIcons.userSlash,
        size: 15,
      ),
    );

    if (widget.embedded) {
      // Desktop master-detail: the host screen supplies the app bar.
      return Column(
        children: [
          Container(
            height: 56,
            padding: const EdgeInsets.only(left: 6, right: 10),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.divider)),
            ),
            child: Row(
              children: [
                Expanded(child: header),
                blockButton,
              ],
            ),
          ),
          Expanded(child: _buildConversationBody(blocked)),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: header,
        actions: [
          Padding(
              padding: const EdgeInsets.only(right: 10), child: blockButton),
        ],
      ),
      body: _buildConversationBody(blocked),
    );
  }

  Widget _buildConversationBody(bool blocked) {
    return SafeArea(
      // Gesture-nav phones draw under the system bar; the input bar clears it.
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            children: [
              if (blocked) _buildBlockedBanner(),
              Expanded(child: _buildThread()),
              _buildTypingIndicator(),
              _buildInputBar(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBlockedBanner() {
    final palette = context.enclavd;
    final name =
        widget.participantName.isEmpty ? 'this user' : widget.participantName;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 9, 9, 9),
        decoration: BoxDecoration(
          color: palette.error.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: palette.error.withValues(alpha: 0.22)),
        ),
        child: Row(
          children: [
            FaIcon(FontAwesomeIcons.ban, size: 13, color: palette.error),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                _blockedByMe
                    ? 'You blocked $name. Messages are paused until you unblock.'
                    : "You can't send messages to $name.",
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.35,
                  color: palette.error,
                ),
              ),
            ),
            if (_blockedByMe) ...[
              const SizedBox(width: 8),
              AppButton(
                label: 'Unblock',
                variant: AppButtonVariant.secondary,
                size: AppButtonSize.small,
                onPressed: _busyBlock ? null : _toggleBlock,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildThread() {
    final palette = context.enclavd;
    if (_loading) return const _ChatSkeleton();
    if (_error != null && _messages.isEmpty) {
      return Center(
        child: AppEmptyState(
          icon: FontAwesomeIcons.triangleExclamation,
          title: 'Could not load messages',
          message: _error,
          actionLabel: 'Try again',
          onAction: _load,
        ),
      );
    }
    if (_messages.isEmpty) {
      return _EmptyThread(
        avatar: widget.participantAvatar,
        rank: widget.participantRank,
        onViewProfile: widget.participantId == null ? null : _openParticipant,
      );
    }

    // Reverse list entries: index 0 is the newest message, rendered at the
    // bottom. Day dividers follow the oldest message of each day so they sit
    // above that day's group when the list is flipped.
    final entries = _threadEntries();
    return Stack(
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            // Reverse list: offset 0 is the newest message at the bottom;
            // the top (oldest end) is maxScrollExtent. Load one window early.
            final metrics = notification.metrics;
            if (metrics.maxScrollExtent > 0 &&
                metrics.pixels >= metrics.maxScrollExtent - 120) {
              _loadOlder();
            }
            return false;
          },
          child: ListView.builder(
            controller: _scroll,
            reverse:
                true, // index 0 = newest; a reader at the bottom stays pinned
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            itemCount: entries.length + (_loadingOlder ? 1 : 0),
            itemBuilder: (context, index) {
              if (index >= entries.length) {
                // Older-page fetch in flight (rendered at the top end).
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Center(
                    child: AppSpinner(size: 18, color: palette.link),
                  ),
                );
              }
              final entry = entries[index];
              if (entry is _DayBreak) {
                return _DayDivider(label: entry.label);
              }
              final message = entry as ChatMessage;
              final isMine = message.isFrom(widget.myUserId);
              // Key by message id so merges never reuse a bubble's element
              // for another message.
              final bubble = _MessageBubble(
                key: ValueKey(message.id),
                message: message,
                isMine: isMine,
                expanded: _visibleTimes.contains(message.id),
                // Click toggles the reveal row (web parity); tombstones have
                // nothing to reveal, so they do not toggle.
                onTap: message.deletedForEveryone
                    ? null
                    : () {
                        setState(() {
                          if (!_visibleTimes.add(message.id)) {
                            _visibleTimes.remove(message.id);
                          }
                        });
                      },
                onLongPress: message.deletedForEveryone
                    ? null
                    : () => _showMessageActions(message),
                onReply: message.deletedForEveryone
                    ? null
                    : () => _startReply(message),
                onForward:
                    message.deletedForEveryone ? null : () => _forward(message),
                onReact: message.deletedForEveryone
                    ? null
                    : (emoji) => _react(message, emoji),
                onDeleteMe: message.deletedForEveryone
                    ? null
                    : () => _deleteMessage(message, 'me'),
                onDeleteEveryone: _canDeleteEveryone(message)
                    ? () => _deleteMessage(message, 'everyone')
                    : null,
              );
              if (message.deletedForEveryone) return bubble;
              // Swipe right to quote — the messenger gesture members expect.
              // confirmDismiss returns false: the bubble springs back while
              // the reply bar slides in above the composer.
              return Dismissible(
                key: ValueKey('reply-swipe-${message.id}'),
                direction: DismissDirection.startToEnd,
                dismissThresholds: const {
                  DismissDirection.startToEnd: 0.22,
                },
                confirmDismiss: (_) async {
                  _startReply(message);
                  return false;
                },
                background: Container(
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.only(left: 22),
                  decoration: BoxDecoration(
                    color: palette.link.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: FaIcon(
                    FontAwesomeIcons.reply,
                    size: 18,
                    color: palette.link,
                  ),
                ),
                child: bubble,
              );
            },
          ),
        ),
        if (_showJump)
          Positioned(
            right: 16,
            bottom: 10,
            child: _JumpToLatest(onTap: _jumpToLatest),
          ),
      ],
    );
  }

  List<Object> _threadEntries() {
    final out = <Object>[];
    for (var i = _messages.length - 1; i >= 0; i--) {
      final message = _messages[i];
      out.add(message);
      final older = i > 0 ? _messages[i - 1] : null;
      final day = _dayKey(message.createdAt);
      final olderDay = older == null ? null : _dayKey(older.createdAt);
      if (older == null || day == null || olderDay != day) {
        out.add(_DayBreak(_dayLabel(message.createdAt)));
      }
    }
    return out;
  }

  String? _dayKey(String dbUtc) {
    final time = parseDbTime(dbUtc)?.toLocal();
    if (time == null) return null;
    return '${time.year}-${time.month}-${time.day}';
  }

  String _dayLabel(String dbUtc) {
    final time = parseDbTime(dbUtc)?.toLocal();
    if (time == null) return '';
    final now = DateTime.now();
    final day = DateTime(time.year, time.month, time.day);
    final today = DateTime(now.year, now.month, now.day);
    final days = today.difference(day).inDays;
    if (days <= 0) return 'Today';
    if (days == 1) return 'Yesterday';
    const weekdays = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    if (days < 7) return weekdays[time.weekday - 1];
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final label = '${time.day} ${months[time.month - 1]}';
    return time.year == now.year ? label : '$label ${time.year}';
  }

  void _onInputChanged(String _) {
    if (_input.text.trim().isNotEmpty && !_typingPingSent && !_blocked) {
      _typingPingSent = true;
      widget.realtime.sendTyping(widget.conversationId, true);
    }
    _typingStopTimer?.cancel();
    _typingStopTimer = Timer(const Duration(seconds: 3), _stopTypingPing);
  }

  void _stopTypingPing() {
    _typingStopTimer?.cancel();
    if (_typingPingSent) {
      _typingPingSent = false;
      widget.realtime.sendTyping(widget.conversationId, false);
    }
  }

  Widget _buildTypingIndicator() {
    if (!_otherTyping) return const SizedBox.shrink();
    final palette = context.enclavd;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          'Typing...',
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            fontStyle: FontStyle.italic,
            color: palette.link,
          ),
        ),
      ),
    );
  }

  Widget _buildInputBar() {
    final palette = context.enclavd;
    final blocked = _blocked;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: palette.background,
        border: Border(top: BorderSide(color: palette.divider)),
      ),
      child: Opacity(
        opacity: blocked ? 0.6 : 1,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_replyTo != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _ReplyComposerBar(
                  message: _replyTo!,
                  isMine: _replyTo!.isFrom(widget.myUserId),
                  author: _replyTo!.isFrom(widget.myUserId)
                      ? 'You'
                      : (_replyTo!.senderName.isNotEmpty
                          ? _replyTo!.senderName
                          : widget.participantName),
                  onClose: _cancelReply,
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    focusNode: _focus,
                    enabled: !_loading && !blocked,
                    minLines: 1,
                    maxLines: 4,
                    textCapitalization: TextCapitalization.sentences,
                    onChanged: _onInputChanged,
                    // Enter inserts a newline; the send button submits.
                    cursorColor: palette.link,
                    // No autofillHints: they detach the IME on Android.
                    style: TextStyle(color: palette.textPrimary, fontSize: 15),
                    decoration: InputDecoration(
                      hintText:
                          blocked ? 'Messages paused' : 'Type your message...',
                      hintStyle: TextStyle(
                        color: palette.textSecondary.withValues(alpha: 0.75),
                        fontSize: 14,
                      ),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 12),
                      filled: true,
                      fillColor: palette.card,
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(22),
                        borderSide: BorderSide(color: palette.border),
                      ),
                      disabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(22),
                        borderSide: BorderSide(color: palette.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(22),
                        borderSide: BorderSide(color: palette.link, width: 1.5),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // Send button: icon-only paper-plane in a circle.
                SizedBox(
                  width: 44,
                  height: 44,
                  child: ElevatedButton(
                    key: const ValueKey('send-button'),
                    onPressed: (_sending || _loading || blocked) ? null : _send,
                    style: ElevatedButton.styleFrom(
                      padding: EdgeInsets.zero,
                      elevation: 0,
                      backgroundColor: palette.primaryButton,
                      foregroundColor: palette.primaryButtonText,
                      disabledBackgroundColor:
                          palette.primaryButton.withValues(alpha: 0.45),
                      shape: const CircleBorder(),
                    ),
                    child: _sending
                        ? AppSpinner(size: 16, color: palette.primaryButtonText)
                        : const FaIcon(FontAwesomeIcons.solidPaperPlane,
                            size: 16),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

const List<String> _reactionPalette = [
  '❤️',
  '😂',
  '😮',
  '😢',
  '👍',
  '🙏',
  '🔥',
];

/// Parses the plain-text envelopes used for replies/forwards. Everything
/// else is ordinary text. Kept deliberately forgiving: a forwarded copy of a
/// reply loses the quote but must still render its body.
class _MessageContent {
  const _MessageContent({
    required this.body,
    this.replyAuthor,
    this.replyText,
    this.forwarded = false,
  });

  final String body;
  final String? replyAuthor;
  final String? replyText;
  final bool forwarded;

  bool get hasReply => replyAuthor != null && replyText != null;

  static const String _forwardPrefix = '↗ Forwarded\n\n';
  static const String _replyPrefix = '↪ ';

  static _MessageContent parse(String raw) {
    if (raw.startsWith(_forwardPrefix)) {
      return _MessageContent(
        forwarded: true,
        body: raw.substring(_forwardPrefix.length),
      );
    }
    if (raw.startsWith(_replyPrefix)) {
      final firstBreak = raw.indexOf('\n');
      if (firstBreak > _replyPrefix.length) {
        final author = raw.substring(_replyPrefix.length, firstBreak).trim();
        final rest = raw.substring(firstBreak + 1);
        final blank = rest.indexOf('\n\n');
        if (blank >= 0) {
          final quoted = rest.substring(0, blank).split('\n');
          if (quoted.isNotEmpty &&
              quoted.every((line) => line.startsWith('▎ '))) {
            final body = rest.substring(blank + 2);
            if (author.isNotEmpty && body.trim().isNotEmpty) {
              return _MessageContent(
                replyAuthor: author,
                replyText: quoted.map((line) => line.substring(2)).join('\n'),
                body: body,
              );
            }
          }
        }
      }
    }
    return _MessageContent(body: raw);
  }
}

/// Composer strip above the input, quoting the message being replied to.
class _ReplyComposerBar extends StatelessWidget {
  const _ReplyComposerBar({
    required this.message,
    required this.isMine,
    required this.author,
    required this.onClose,
  });

  final ChatMessage message;
  final bool isMine;
  final String author;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final text = _MessageContent.parse(message.message).body;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 7, 4, 7),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(12),
        border: Border(left: BorderSide(color: palette.link, width: 3)),
      ),
      child: Row(
        children: [
          FaIcon(FontAwesomeIcons.reply, size: 13, color: palette.link),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Replying to $author',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.link,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  text.replaceAll('\n', ' '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          InkWell(
            onTap: onClose,
            borderRadius: BorderRadius.circular(999),
            child: Padding(
              padding: const EdgeInsets.all(7),
              child: FaIcon(
                FontAwesomeIcons.circleXmark,
                size: 14,
                color: palette.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Long-press menu: quick reactions plus reply/forward/copy/delete.
class _MessageActionSheet extends StatelessWidget {
  const _MessageActionSheet({
    required this.message,
    required this.preview,
    required this.isMine,
    required this.canDeleteEveryone,
  });

  final ChatMessage message;
  final String preview;
  final bool isMine;
  final bool canDeleteEveryone;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    String? myEmoji;
    for (final reaction in message.reactions) {
      if (reaction.mine) myEmoji = reaction.emoji;
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(8, 7, 10, 7),
          decoration: BoxDecoration(
            color: palette.cardSecondary,
            borderRadius: BorderRadius.circular(10),
            border: Border(left: BorderSide(color: palette.link, width: 3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isMine
                    ? 'You'
                    : (message.senderName.isNotEmpty
                        ? message.senderName
                        : 'Message'),
                style: TextStyle(
                  color: palette.link,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                preview,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: palette.textPrimary,
                  fontSize: 13,
                  height: 1.3,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final emoji in _reactionPalette)
              InkWell(
                onTap: () => Navigator.of(context).pop('react:$emoji'),
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: myEmoji == emoji
                        ? palette.link.withValues(alpha: 0.14)
                        : Colors.transparent,
                    shape: BoxShape.circle,
                    border: myEmoji == emoji
                        ? Border.all(color: palette.link, width: 1.2)
                        : null,
                  ),
                  child: Text(emoji, style: const TextStyle(fontSize: 19)),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Divider(color: palette.divider, height: 1),
        const SizedBox(height: 4),
        _SheetAction(
          icon: FontAwesomeIcons.reply,
          label: 'Reply',
          onTap: () => Navigator.of(context).pop('reply'),
        ),
        _SheetAction(
          icon: FontAwesomeIcons.shareNodes,
          label: 'Forward',
          onTap: () => Navigator.of(context).pop('forward'),
        ),
        _SheetAction(
          icon: FontAwesomeIcons.copy,
          label: 'Copy text',
          onTap: () => Navigator.of(context).pop('copy'),
        ),
        if (!isMine)
          _SheetAction(
            icon: FontAwesomeIcons.flag,
            label: 'Report message',
            onTap: () => Navigator.of(context).pop('report'),
          ),
        if (isMine && canDeleteEveryone)
          _SheetAction(
            icon: FontAwesomeIcons.solidTrashCan,
            label: 'Delete for everyone',
            color: palette.error,
            onTap: () => Navigator.of(context).pop('delete-everyone'),
          ),
        _SheetAction(
          icon: FontAwesomeIcons.solidTrashCan,
          label: 'Delete for me',
          color: palette.textSecondary,
          onTap: () => Navigator.of(context).pop('delete-me'),
        ),
      ],
    );
  }
}

class _SheetAction extends StatelessWidget {
  const _SheetAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  final FaIconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final fg = color ?? palette.textPrimary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        child: Row(
          children: [
            SizedBox(
              width: 22,
              child: Center(
                child: FaIcon(icon, size: 14, color: fg),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              label,
              style: TextStyle(
                color: fg,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Conversation picker for forwarding. Sends the prepared payload into the
/// chosen thread, then pops with the participant name for the toast.
class _ForwardPicker extends StatefulWidget {
  const _ForwardPicker({
    required this.messages,
    required this.currentConversationId,
    required this.payload,
  });

  final MessagesService messages;
  final int currentConversationId;
  final String payload;

  @override
  State<_ForwardPicker> createState() => _ForwardPickerState();
}

class _ForwardPickerState extends State<_ForwardPicker> {
  List<Conversation> _conversations = const [];
  bool _loading = true;
  String? _error;
  int? _sendingId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await widget.messages.conversations();
      if (!mounted) return;
      setState(() {
        _conversations = [
          for (final c in list)
            if (c.id != widget.currentConversationId) c,
        ];
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load conversations.';
      });
    }
  }

  Future<void> _send(Conversation conversation) async {
    if (_sendingId != null) return;
    setState(() {
      _sendingId = conversation.id;
      _error = null;
    });
    try {
      await widget.messages.send(conversation.id, widget.payload);
      if (!mounted) return;
      Navigator.of(context).pop(conversation.participantName);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _sendingId = null;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _sendingId = null;
        _error = 'Could not forward the message. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: AppSpinner(size: 22)),
      );
    }
    if (_conversations.isEmpty) {
      return AppEmptyState(
        icon: FontAwesomeIcons.solidCommentDots,
        title: _error ?? 'No other conversations',
        message: _error ?? 'Start a conversation from a member profile first.',
        actionLabel: _error == null ? null : 'Try again',
        onAction: _error == null ? null : _load,
        compact: true,
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_error != null)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: palette.error.withValues(alpha: 0.09),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: palette.error.withValues(alpha: 0.2)),
            ),
            child: Text(
              _error!,
              style: TextStyle(color: palette.error, fontSize: 12.5),
            ),
          ),
        Flexible(
          child: ListView.separated(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            itemCount: _conversations.length,
            separatorBuilder: (_, __) => const SizedBox(height: 6),
            itemBuilder: (context, index) {
              final conversation = _conversations[index];
              final sending = _sendingId == conversation.id;
              final avatarUrl = resolveAvatarUrl(
                AppConfig.apiBaseUrl,
                conversation.participantAvatar,
              );
              return InkWell(
                onTap: _sendingId == null ? () => _send(conversation) : null,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  child: Row(
                    children: [
                      EnclavdAvatar(
                        size: 38,
                        url: avatarUrl,
                        rank: conversation.participantRank,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              conversation.participantName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: palette.textPrimary,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (conversation.lastMessage.isNotEmpty)
                              Text(
                                conversation.lastMessage,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: palette.textSecondary,
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      sending
                          ? const AppSpinner(size: 18)
                          : FaIcon(
                              FontAwesomeIcons.solidPaperPlane,
                              size: 14,
                              color: palette.link,
                            ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _ChatHeader extends StatelessWidget {
  const _ChatHeader({
    required this.name,
    required this.avatar,
    required this.rank,
    required this.online,
    required this.blocked,
    this.onTap,
  });

  final String name;
  final String? avatar;
  final String? rank;
  final bool online;
  final bool blocked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final light = Theme.of(context).brightness == Brightness.light;
    final status = blocked ? 'Blocked' : (online ? 'Online' : 'Offline');
    final statusColor = blocked
        ? palette.error
        : online
            ? (light ? const Color(0xFF15803D) : const Color(0xFF4ADE80))
            : palette.textSecondary;
    final dotColor = blocked
        ? palette.error
        : online
            ? const Color(0xFF22C55E)
            : palette.textSecondary.withValues(alpha: 0.55);
    final avatarUrl =
        avatar == null ? null : resolveAvatarUrl(AppConfig.apiBaseUrl, avatar!);

    return Row(
      children: [
        Padding(
          padding: const EdgeInsets.only(right: 11),
          child: SizedBox(
            width: 36,
            height: 36,
            child: avatarUrl == null
                ? Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: palette.card,
                      border: Border.all(color: palette.border),
                    ),
                    child: Center(
                      child: FaIcon(
                        FontAwesomeIcons.solidUser,
                        size: 15,
                        color: palette.textSecondary,
                      ),
                    ),
                  )
                : EnclavdAvatar(size: 36, url: avatarUrl, rank: rank),
          ),
        ),
        Expanded(
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: dotColor,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        status,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: statusColor,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DayBreak {
  const _DayBreak(this.label);

  final String label;
}

class _DayDivider extends StatelessWidget {
  const _DayDivider({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    if (label.isEmpty) return const SizedBox(height: 8);
    final palette = context.enclavd;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Expanded(child: Divider(height: 1, color: palette.divider)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              label.toUpperCase(),
              style: TextStyle(
                color: palette.textSecondary,
                fontSize: 10,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.8,
              ),
            ),
          ),
          Expanded(child: Divider(height: 1, color: palette.divider)),
        ],
      ),
    );
  }
}

class _JumpToLatest extends StatelessWidget {
  const _JumpToLatest({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    return Semantics(
      button: true,
      label: 'Jump to latest messages',
      child: Material(
        color: palette.card,
        elevation: 3,
        shadowColor: Colors.black26,
        shape: CircleBorder(side: BorderSide(color: palette.border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 38,
            height: 38,
            child: Center(
              child: FaIcon(
                FontAwesomeIcons.anglesDown,
                size: 14,
                color: palette.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyThread extends StatelessWidget {
  const _EmptyThread(
      {required this.avatar, required this.rank, this.onViewProfile});

  final String? avatar;
  final String? rank;
  final VoidCallback? onViewProfile;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final avatarUrl =
        avatar == null ? null : resolveAvatarUrl(AppConfig.apiBaseUrl, avatar!);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (avatarUrl != null)
                EnclavdAvatar(size: 72, url: avatarUrl, rank: rank)
              else
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: palette.card,
                    border: Border.all(color: palette.border),
                  ),
                  child: Center(
                    child: FaIcon(
                      FontAwesomeIcons.solidUser,
                      size: 26,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              const SizedBox(height: 18),
              Text(
                'No messages yet',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: palette.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Send a message to start the conversation.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: palette.textSecondary,
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
              if (onViewProfile != null) ...[
                const SizedBox(height: 18),
                AppButton(
                  label: 'View profile',
                  icon: FontAwesomeIcons.user,
                  variant: AppButtonVariant.secondary,
                  size: AppButtonSize.small,
                  onPressed: onViewProfile,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ChatSkeleton extends StatelessWidget {
  const _ChatSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
      children: const [
        Align(
          alignment: Alignment.centerLeft,
          child: ShimmerBox(width: 188, height: 42, borderRadius: 18),
        ),
        SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: ShimmerBox(width: 246, height: 58, borderRadius: 18),
        ),
        SizedBox(height: 18),
        Align(
          alignment: Alignment.centerRight,
          child: ShimmerBox(width: 152, height: 42, borderRadius: 18),
        ),
        SizedBox(height: 10),
        Align(
          alignment: Alignment.centerRight,
          child: ShimmerBox(width: 212, height: 54, borderRadius: 18),
        ),
        SizedBox(height: 18),
        Align(
          alignment: Alignment.centerLeft,
          child: ShimmerBox(width: 132, height: 40, borderRadius: 18),
        ),
        SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: ShimmerBox(width: 228, height: 66, borderRadius: 18),
        ),
      ],
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    super.key,
    required this.message,
    required this.isMine,
    required this.expanded,
    this.onTap,
    this.onLongPress,
    this.onReply,
    this.onForward,
    this.onReact,
    this.onDeleteMe,
    this.onDeleteEveryone,
  });

  final ChatMessage message;
  final bool isMine;

  /// The click-to-reveal row (time + actions) is visible.
  final bool expanded;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onReply;
  final VoidCallback? onForward;
  final ValueChanged<String>? onReact;
  final VoidCallback? onDeleteMe;
  final VoidCallback? onDeleteEveryone;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final light = Theme.of(context).brightness == Brightness.light;
    final maxWidth = math.min(MediaQuery.sizeOf(context).width * 0.78, 520.0);
    final tombstone = message.deletedForEveryone;
    final content = _MessageContent.parse(message.message);
    final bubbleText = tombstone
        ? (isMine ? 'You deleted this message' : 'This message was deleted')
        : content.body;

    final fill = tombstone
        ? palette.cardSecondary
        : isMine
            ? (light ? const Color(0xFF2563EB) : const Color(0xFF1D4ED8))
            : palette.card;
    final ink = tombstone
        ? palette.textSecondary
        : isMine
            ? Colors.white
            : palette.textPrimary;

    final bubble = Container(
      constraints: BoxConstraints(maxWidth: maxWidth),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: fill,
        border:
            (tombstone || !isMine) ? Border.all(color: palette.border) : null,
        borderRadius: BorderRadius.only(
          // Rounded bubbles with the sender-side top corner tucked in.
          topLeft: Radius.circular(isMine ? 18 : 6),
          topRight: Radius.circular(isMine ? 6 : 18),
          bottomLeft: const Radius.circular(18),
          bottomRight: const Radius.circular(18),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!tombstone && content.forwarded) ...[
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FaIcon(
                  FontAwesomeIcons.shareNodes,
                  size: 9,
                  color: ink.withValues(alpha: 0.7),
                ),
                const SizedBox(width: 5),
                Text(
                  'Forwarded',
                  style: TextStyle(
                    color: ink.withValues(alpha: 0.7),
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
          ],
          if (!tombstone && content.hasReply) ...[
            _QuoteCard(
              author: content.replyAuthor!,
              text: content.replyText!,
              isMine: isMine,
              light: light,
            ),
            const SizedBox(height: 6),
          ],
          Text(
            bubbleText,
            style: TextStyle(
              color: ink,
              fontSize: 14.5,
              height: 1.38,
              fontStyle: tombstone ? FontStyle.italic : FontStyle.normal,
            ),
          ),
          if (!tombstone && message.reactions.isNotEmpty)
            _ReactionRow(
              reactions: message.reactions,
              isMine: isMine,
              onTap: onReact,
            ),
        ],
      ),
    );

    // Reveal-on-click row: the datetime sits on its own line (with the
    // receipt for sent messages) and the actions render BELOW it as small
    // chips. Tombstones reveal nothing.
    Widget? metaRow;
    if (expanded && !tombstone) {
      final metaInk = palette.textSecondary;
      final timeLine = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            formatMessageTime(message.createdAt),
            style: TextStyle(fontSize: 10.5, color: metaInk),
          ),
          if (isMine) ...[
            const SizedBox(width: 8),
            FaIcon(
              message.isRead == true
                  ? FontAwesomeIcons.checkDouble
                  : FontAwesomeIcons.check,
              key: ValueKey('receipt-${message.id}'),
              size: 10,
              color: message.isRead == true ? palette.link : metaInk,
            ),
          ],
        ],
      );

      final actionChildren = <Widget>[];
      void addAction(
        FaIconData icon,
        String label,
        Color color,
        VoidCallback? onTap,
      ) {
        if (onTap == null) return;
        actionChildren.add(GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: palette.card,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: palette.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FaIcon(icon, size: 10, color: color),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    height: 1.2,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ));
      }

      addAction(FontAwesomeIcons.reply, 'Reply', metaInk, onReply);
      addAction(FontAwesomeIcons.shareNodes, 'Forward', metaInk, onForward);
      addAction(FontAwesomeIcons.copy, 'Copy', metaInk, () {
        Clipboard.setData(ClipboardData(text: content.body));
      });
      addAction(
        FontAwesomeIcons.solidTrashCan,
        'Delete for me',
        palette.textSecondary,
        onDeleteMe,
      );
      addAction(
        FontAwesomeIcons.solidTrashCan,
        'Delete for everyone',
        palette.error,
        onDeleteEveryone,
      );

      metaRow = Padding(
        padding: EdgeInsets.only(top: 3, right: isMine ? 2 : 0),
        child: Column(
          crossAxisAlignment:
              isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            timeLine,
            if (actionChildren.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: isMine ? WrapAlignment.end : WrapAlignment.start,
                  children: actionChildren,
                ),
              ),
          ],
        ),
      );
    }

    final gesture = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      child: bubble,
    );

    if (isMine) {
      // Check = sent, double-check in the link tone = seen. The receipt sits
      // pinned to the bubble while collapsed and moves into the reveal row
      // once expanded; tombstones carry no receipts at all.
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Flexible(child: gesture),
                if (!tombstone && !expanded) ...[
                  const SizedBox(width: 5),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: FaIcon(
                      message.isRead == true
                          ? FontAwesomeIcons.checkDouble
                          : FontAwesomeIcons.check,
                      key: ValueKey('receipt-${message.id}'),
                      size: 11,
                      color: message.isRead == true
                          ? palette.link
                          : palette.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
            if (metaRow != null) metaRow,
          ],
        ),
      );
    }
    // Received.
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          gesture,
          if (metaRow != null) metaRow,
        ],
      ),
    );
  }
}

/// Quote card shown inside a reply bubble.
class _QuoteCard extends StatelessWidget {
  const _QuoteCard({
    required this.author,
    required this.text,
    required this.isMine,
    required this.light,
  });

  final String author;
  final String text;
  final bool isMine;
  final bool light;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    // The quote gets a contrasting surface per bubble so it never reads as
    // more of the same colour: a neutral card on blue, a quieter inset on
    // the grey bubble.
    final Color surface;
    final Color bar;
    final Color authorColor;
    final Color bodyColor;
    if (isMine) {
      surface = light ? Colors.white : palette.card;
      bar = light ? palette.link : Colors.white.withValues(alpha: 0.7);
      authorColor = light ? palette.link : Colors.white;
      bodyColor = light
          ? palette.textPrimary.withValues(alpha: 0.9)
          : Colors.white.withValues(alpha: 0.88);
    } else {
      surface = palette.background.withValues(alpha: light ? 0.55 : 0.6);
      bar = palette.link;
      authorColor = palette.link;
      bodyColor = palette.textPrimary.withValues(alpha: 0.85);
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(8),
        border: Border(left: BorderSide(color: bar, width: 3)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            author,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: authorColor,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            text,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: bodyColor,
              fontSize: 12.5,
              height: 1.3,
            ),
          ),
        ],
      ),
    );
  }
}

/// Aggregated reaction pills under a bubble.
class _ReactionRow extends StatelessWidget {
  const _ReactionRow({
    required this.reactions,
    required this.isMine,
    this.onTap,
  });

  final List<MessageReaction> reactions;
  final bool isMine;
  final ValueChanged<String>? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 5,
        runSpacing: 4,
        children: [
          for (final reaction in reactions)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap == null ? null : () => onTap!(reaction.emoji),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: isMine
                      ? Colors.white.withValues(alpha: 0.16)
                      : palette.cardSecondary,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: reaction.mine
                        ? (isMine ? Colors.white : palette.link)
                        : (isMine
                            ? Colors.white.withValues(alpha: 0.22)
                            : palette.border),
                    width: reaction.mine ? 1.2 : 1,
                  ),
                ),
                child: Text(
                  reaction.count > 1
                      ? '${reaction.emoji} ${reaction.count}'
                      : reaction.emoji,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.2,
                    color: isMine ? Colors.white : palette.textPrimary,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Local DB-style UTC timestamp; the next poll replaces it with the server row.
String _nowDbString() {
  final t = DateTime.now().toUtc();
  String p(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${p(t.month)}-${p(t.day)} '
      '${p(t.hour)}:${p(t.minute)}:${p(t.second)}';
}

/// Root-relative avatar path -> absolute URL.
String resolveAvatarUrl(String base, String path) =>
    path.startsWith('/') ? '$base$path' : path;
