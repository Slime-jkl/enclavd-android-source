import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import '../api/api_client.dart';
import '../api/invitations_service.dart';
import '../main.dart';
import '../theme/enclavd_theme.dart';
import '../widgets/ui/desktop_frame.dart';
import '../widgets/error_view.dart';
import '../widgets/ui/app_button.dart';
import '../services/analytics_service.dart';

class InvitationsScreen extends StatefulWidget {
  const InvitationsScreen({super.key, this.invitations});

  /// Injected for tests (real screen resolves AppServices.current).
  final InvitationsService? invitations;

  @override
  State<InvitationsScreen> createState() => _InvitationsScreenState();
}

class _InvitationsScreenState extends State<InvitationsScreen> {
  AppServices? _services;

  bool _loading = true;
  bool _creating = false;
  String? _error;
  InvitationList? _list;

  InvitationsService get _invitations =>
      widget.invitations ?? _services!.invitations;

  @override
  void initState() {
    super.initState();
    trackScreen('/invitations');
    _load();
  }

  Future<void> _load() async {
    if (widget.invitations == null) {
      _services ??= AppServices.current ?? await AppServices.create();
    }
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await _invitations.list();
      if (!mounted) return;
      setState(() {
        _list = list;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Failed to load invitations.';
        _loading = false;
      });
    }
  }

  Future<void> _create() async {
    setState(() => _creating = true);
    try {
      final created = await _invitations.create();
      trackEvent('invitation_created', props: {
        'invite_count': created.inviteCount,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Invitation created - valid for 30 days'),
        duration: Duration(seconds: 3),
      ));
      // Merge the new invite into the list (newest first) + fresh count.
      setState(() {
        final items = [created.item, ...?_list?.items];
        _list = InvitationList(inviteCount: created.inviteCount, items: items);
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to create invitation.')));
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _delete(Invitation invite) async {
    // Site modal: confirm with the "no refund" warning.
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.enclavd.card,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: context.enclavd.border)),
        title: const Text('Delete Invitation'),
        content: Text(
          'Are you sure you want to delete this invitation?\n'
          'Active invitations will not be refunded.',
          style: TextStyle(color: context.enclavd.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFDC2626)),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      final count = await _invitations.delete(invite.id);
      if (!mounted) return;
      setState(() {
        _list = InvitationList(
          inviteCount: count,
          items: [
            for (final i in _list?.items ?? const <Invitation>[])
              if (i.id != invite.id) i,
          ],
        );
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _copy(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Invitation code copied'),
      duration: Duration(seconds: 2),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Invitations')),
      body: SafeArea(child: DesktopFrame(maxWidth: 780, child: _buildBody())),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(
        child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (_error != null) {
      return ErrorView(message: _error!, onRetry: _load);
    }
    final list = _list!;
    return RefreshIndicator(
      color: context.enclavd.link,
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          // Members can create codes even with no invite balance, as on
          // the website; the count is only a label when one is available.
          AppButton(
            label: list.inviteCount > 0
                ? 'Create Invite (${list.inviteCount} left)'
                : 'Create Invite',
            icon: FontAwesomeIcons.bolt,
            expand: true,
            loading: _creating,
            onPressed: _creating ? null : _create,
          ),
          const SizedBox(height: 14),
          if (list.items.isEmpty)
            const _EmptyState()
          else
            for (final invite in list.items) ...[
              _InviteCard(
                key: ValueKey(invite.id),
                invite: invite,
                onCopy: () => _copy(invite.code),
                onDelete: invite.deletable ? () => _delete(invite) : null,
              ),
              const SizedBox(height: 10),
            ],
        ],
      ),
    );
  }
}

class _InviteCard extends StatefulWidget {
  const _InviteCard({
    super.key,
    required this.invite,
    required this.onCopy,
    required this.onDelete,
  });

  final Invitation invite;
  final VoidCallback onCopy;
  final VoidCallback? onDelete;

  @override
  State<_InviteCard> createState() => _InviteCardState();
}

class _InviteCardState extends State<_InviteCard> {
  /// Codes are generated secrets, so they stay blurred until the owner asks
  /// to see them. Copying works while hidden and does not reveal them.
  bool _revealed = false;

  @override
  Widget build(BuildContext context) {
    final invite = widget.invite;
    final statusColor = switch (invite.status) {
      'accepted' => context.enclavd.link,
      'expired' => context.enclavd.error,
      _ => context.enclavd.warning, // pending
    };
    return Container(
      padding: const EdgeInsets.all(14),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: context.enclavd.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.enclavd.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // The site's code chip (secondaryCardColor + mono).
              Expanded(
                child: Container(
                  padding: const EdgeInsets.only(left: 12, right: 2),
                  decoration: BoxDecoration(
                    color: context.enclavd.cardSecondary,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: _codeText(context, invite.code),
                        ),
                      ),
                      IconButton(
                        onPressed: () => setState(() => _revealed = !_revealed),
                        icon: FaIcon(
                          _revealed
                              ? FontAwesomeIcons.solidEyeSlash
                              : FontAwesomeIcons.solidEye,
                          size: 13,
                          color: context.enclavd.textSecondary,
                        ),
                        tooltip: _revealed ? 'Hide code' : 'Show code',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints:
                            const BoxConstraints(minWidth: 32, minHeight: 32),
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                onPressed: widget.onCopy,
                icon: FaIcon(FontAwesomeIcons.solidCopy,
                    size: 14, color: context.enclavd.link),
                tooltip: 'Copy code',
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _StatusLabel(status: invite.status, color: statusColor),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Expires: ${formatInviteExpiry(invite.validUntil)}',
                  style: TextStyle(
                      fontSize: 12.5, color: context.enclavd.textSecondary),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              // Kept on the footer row, well away from Copy, so a mis-tap
              // cannot delete an invite while trying to copy its code.
              if (widget.onDelete != null)
                IconButton(
                  onPressed: widget.onDelete,
                  icon: FaIcon(FontAwesomeIcons.solidTrashCan,
                      size: 14, color: context.enclavd.likeActive),
                  tooltip: 'Delete',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 36, minHeight: 32),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _codeText(BuildContext context, String code) {
    Widget text = Text(
      code,
      maxLines: 1,
      style: TextStyle(
        fontFamily: 'monospace',
        fontSize: 13,
        color: context.enclavd.textPrimary,
      ),
    );
    if (_revealed) return text;

    // Blur the glyphs themselves (not an overlay) so the code cannot be read
    // while hidden; screen readers get a neutral label instead of the code.
    return Semantics(
      label: 'Invitation code hidden',
      child: ExcludeSemantics(
        child: ImageFiltered(
          imageFilter: ui.ImageFilter.blur(sigmaX: 5, sigmaY: 5),
          child: text,
        ),
      ),
    );
  }
}

class _StatusLabel extends StatelessWidget {
  const _StatusLabel({required this.status, required this.color});

  final String status;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final label =
        status.isEmpty ? status : status[0].toUpperCase() + status.substring(1);
    return Text(
      label,
      style: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        color: color,
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: context.enclavd.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.enclavd.border),
      ),
      child: Column(
        children: [
          FaIcon(FontAwesomeIcons.ticket,
              size: 30, color: context.enclavd.link),
          const SizedBox(height: 12),
          const Text('No Active Invitations',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(
            "You haven't created any invitations yet.",
            textAlign: TextAlign.center,
            style: TextStyle(color: context.enclavd.textSecondary),
          ),
        ],
      ),
    );
  }
}
