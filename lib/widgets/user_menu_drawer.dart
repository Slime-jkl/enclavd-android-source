import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/app_config.dart';
import '../screens/account_settings_screen.dart';
import '../screens/diary_screen.dart';
import '../screens/invitations_screen.dart';
import '../screens/legal_screen.dart';
import '../screens/quote_settings_screen.dart';
import '../screens/ranks_screen.dart';
import '../screens/report_issue_screen.dart';
import '../screens/settings_screen.dart';
import '../theme/enclavd_theme.dart';
import 'brand_logo.dart';

class UserMenuDrawer extends StatelessWidget {
  const UserMenuDrawer({
    super.key,
    required this.onSignOut,
  });

  /// Wired by the owning screen: logs out via api/v1 and returns to login.
  final VoidCallback onSignOut;

  void _push(BuildContext context, Widget screen) {
    Navigator.of(context).pop(); // close the drawer first
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  Future<void> _openSite(String path) async {
    try {
      await launchUrl(
        Uri.parse('${AppConfig.apiBaseUrl}$path'),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      // Defensive, like every other launcher call.
    }
  }

  @override
  Widget build(BuildContext context) {
    return Drawer(
      backgroundColor: context.enclavd.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(20)),
      ),
      child: SafeArea(
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            const _SectionLabel('Account'),
            _MenuItem(
              icon: FontAwesomeIcons.userPen,
              label: 'Account settings',
              onTap: () => _push(context, const AccountSettingsScreen()),
            ),
            _MenuItem(
              icon: FontAwesomeIcons.gear,
              label: 'App settings',
              onTap: () => _push(context, const SettingsScreen()),
            ),
            _MenuItem(
              icon: FontAwesomeIcons.quoteLeft,
              label: 'Quote of the day',
              onTap: () => _push(context, const QuoteSettingsScreen()),
            ),
            _MenuItem(
              icon: FontAwesomeIcons.book,
              label: 'Your Journal',
              onTap: () => _push(context, const DiaryScreen()),
            ),
            const _SectionLabel('Community'),
            _MenuItem(
              icon: FontAwesomeIcons.medal,
              label: 'Rank',
              onTap: () => _push(context, const RanksScreen()),
            ),
            _MenuItem(
              icon: FontAwesomeIcons.ticket,
              label: 'Invitations',
              onTap: () => _push(context, const InvitationsScreen()),
            ),
            const _SectionLabel('Support'),
            _MenuItem(
              icon: FontAwesomeIcons.scaleBalanced,
              label: 'Legal',
              onTap: () => _push(context, const LegalScreen()),
            ),
            _MenuItem(
              icon: FontAwesomeIcons.flag,
              label: 'Report an issue',
              onTap: () => _push(context, const ReportIssueScreen()),
            ),
            Divider(
              height: 24,
              indent: 16,
              endIndent: 16,
              color: context.enclavd.divider,
            ),
            _MenuItem(
              icon: FontAwesomeIcons.arrowRightFromBracket,
              label: 'Sign out',
              onTap: onSignOut,
            ),
            // The about card (moved from the app settings screen).
            const SizedBox(height: 20),
            const _SectionLabel('About'),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: context.enclavd.card,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: context.enclavd.border),
                ),
                child: Column(
                  children: [
                    const BrandLogo(height: 22),
                    const SizedBox(height: 10),
                    const Text('iOS/Android native app',
                        style: TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 15)),
                    const SizedBox(height: 2),
                    Text('Community Powered',
                        style: TextStyle(
                            color: context.enclavd.textSecondary,
                            fontSize: 12)),
                    const SizedBox(height: 12),
                    TextButton.icon(
                      onPressed: () => _openSite('/changelog'),
                      icon: FaIcon(FontAwesomeIcons.scroll,
                          size: 14, color: context.enclavd.link),
                      label: const Text('What\'s new'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.1,
          color: context.enclavd.textSecondary,
        ),
      ),
    );
  }
}

class _MenuItem extends StatelessWidget {
  const _MenuItem({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final FaIconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
      leading: FaIcon(icon, size: 18, color: context.enclavd.link),
      title: Text(label,
          style: TextStyle(fontSize: 14, color: context.enclavd.textPrimary)),
      trailing: onTap == null
          ? null
          : FaIcon(FontAwesomeIcons.chevronRight,
              size: 12, color: context.enclavd.textSecondary),
      onTap: onTap,
    );
  }
}
