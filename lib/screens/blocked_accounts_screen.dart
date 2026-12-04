import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/material.dart';

import '../api/auth_service.dart';
import '../api/blocks_service.dart';
import '../config/app_config.dart';
import '../main.dart';
import '../theme/enclavd_theme.dart';
import '../widgets/content_actions_sheet.dart';
import '../widgets/enclavd_avatar.dart';
import '../widgets/error_view.dart';
import '../widgets/ui/app_button.dart';
import '../widgets/ui/app_surface.dart';

/// Lists the members the signed-in account has blocked, with a one-tap
/// unblock. Reached from Account settings.
class BlockedAccountsScreen extends StatefulWidget {
  const BlockedAccountsScreen({super.key});

  static const routeName = '/blocked-accounts';

  @override
  State<BlockedAccountsScreen> createState() => _BlockedAccountsScreenState();
}

class _BlockedAccountsScreenState extends State<BlockedAccountsScreen> {
  BlocksService? _blocks;
  List<BlockedUser> _users = const [];
  bool _loading = true;
  String? _error;
  final Set<int> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final services = AppServices.current ?? await AppServices.create();
      if (!mounted) return;
      _blocks = services.blocks;
      final users = await _blocks!.list();
      if (!mounted) return;
      setState(() {
        _users = users;
        _loading = false;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load your blocked accounts.';
      });
    }
  }

  Future<void> _unblock(BlockedUser user) async {
    final blocks = _blocks;
    if (blocks == null || _busy.contains(user.id)) return;
    final confirmed = await confirmBlockUser(
      context,
      username: user.username,
      unblock: true,
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy.add(user.id));
    try {
      await blocks.unblock(user.id);
      if (!mounted) return;
      setState(() {
        _users = _users.where((u) => u.id != user.id).toList(growable: false);
        _busy.remove(user.id);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy.remove(user.id));
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(
          content: Text('Could not unblock this account. Please try again.'),
        ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(
        backgroundColor: palette.card,
        title: const Text('Blocked accounts'),
        foregroundColor: palette.textPrimary,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? ErrorView(message: _error!, onRetry: _load)
              : _users.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FaIcon(
                              FontAwesomeIcons.ban,
                              size: 36,
                              color: palette.textSecondary,
                            ),
                            const SizedBox(height: 14),
                            Text(
                              'You have not blocked anyone.',
                              style: TextStyle(
                                color: palette.textSecondary,
                                fontSize: 14,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: _users.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final user = _users[index];
                        final busy = _busy.contains(user.id);
                        return AppSurface(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              EnclavdAvatar(
                                size: 42,
                                url: resolveMediaUrl(
                                  AppConfig.apiBaseUrl,
                                  avatarPath: user.profilePictureUrl,
                                ),
                                rank: user.isBanned ? 'Blocked' : user.rank,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '@${user.username}',
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: palette.textPrimary,
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      user.createdAt.isEmpty
                                          ? 'Blocked'
                                          : 'Blocked ${user.createdAt}',
                                      style: TextStyle(
                                        color: palette.textSecondary,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              busy
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : AppButton(
                                      label: 'Unblock',
                                      variant: AppButtonVariant.secondary,
                                      size: AppButtonSize.small,
                                      onPressed: () => _unblock(user),
                                    ),
                            ],
                          ),
                        );
                      },
                    ),
    );
  }
}
