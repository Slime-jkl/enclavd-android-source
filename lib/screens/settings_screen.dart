import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/background_keep_alive.dart';
import '../services/message_notifications.dart';
import '../services/push/push_transport.dart';
import '../services/social_notifications.dart';
import '../services/sound_service.dart';
import '../theme/enclavd_theme.dart';
import '../widgets/ui/desktop_frame.dart';
import '../services/analytics_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  static const routeName = '/settings';

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with WidgetsBindingObserver {
  static const _prefsKey = 'sounds_enabled';
  static const _notifPrefsKey = MessageNotifications.enabledPrefsKey;
  static const _socialNotifPrefsKey = SocialNotifications.enabledPrefsKey;

  bool? _soundsEnabled; // null until loaded
  bool? _notificationsEnabled; // null until loaded
  bool? _socialNotificationsEnabled; // null until loaded
  bool? _keepAliveEnabled; // null until loaded
  bool? _analyticsEnabled; // null until loaded (or when analytics is off)
  bool? _osBlocked; // null until checked; true = OS denies notifications

  @override
  void initState() {
    super.initState();
    trackScreen('/settings');
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The user may have changed notification permission in iOS/Android
    // Settings; re-scan as soon as the app is back in the foreground.
    if (state == AppLifecycleState.resumed) _refreshOsBlocked();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool(_prefsKey) ?? true;
    SoundService.muted = !enabled;
    final notifications = prefs.getBool(_notifPrefsKey) ?? true;
    final social = prefs.getBool(_socialNotifPrefsKey) ?? true;
    final keepAlive = await BackgroundKeepAlive.isEnabled();
    if (!mounted) return;
    setState(() {
      _soundsEnabled = enabled;
      _notificationsEnabled = notifications;
      _socialNotificationsEnabled = social;
      _keepAliveEnabled = keepAlive;
      _analyticsEnabled = AnalyticsService.instance?.isEnabled;
    });
    await _refreshOsBlocked();
  }

  Future<void> _refreshOsBlocked() async {
    final notifications = MessageNotifications.instance;
    var blocked = false;
    if (notifications != null && _notificationsEnabled == true) {
      blocked = !await notifications.osNotificationsEnabled();
    }
    if (!mounted) return;
    setState(() => _osBlocked = blocked);
  }

  Future<void> _toggleSounds(bool enabled) async {
    setState(() => _soundsEnabled = enabled);
    SoundService.muted = !enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefsKey, enabled);
  }

  Future<void> _toggleNotifications(bool enabled) async {
    setState(() => _notificationsEnabled = enabled);
    await MessageNotifications.instance?.setEnabled(enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_notifPrefsKey, enabled);
    // The re-request may have been denied again; re-check the OS state.
    await _refreshOsBlocked();
  }

  Future<void> _toggleSocialNotifications(bool enabled) async {
    setState(() => _socialNotificationsEnabled = enabled);
    await SocialNotifications.instance?.setEnabled(enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_socialNotifPrefsKey, enabled);
  }

  Future<void> _toggleKeepAlive(bool enabled) async {
    setState(() => _keepAliveEnabled = enabled);
    await BackgroundKeepAlive.setEnabled(enabled);
  }

  Future<void> _toggleAnalytics(bool enabled) async {
    setState(() => _analyticsEnabled = enabled);
    await AnalyticsService.instance?.setEnabled(enabled);
  }

  Future<void> _toggleLightMode(bool enabled) async {
    await ThemePrefs.setLightMode(enabled);
  }

  String get _deliveryModeText {
    final mode = PushManager.instance?.activeLabel;
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      if (mode != null && mode != PushManager.fallbackLabel) {
        return '$mode - instant background alerts';
      }
      return 'Push is not active - allow notifications in iOS Settings '
          'and reopen the app';
    }
    if (mode != null && mode != PushManager.fallbackLabel) {
      return '$mode - instant background alerts';
    }
    return '15-minute background checks - install a Unified Push '
        'distributor (ntfy, Conversations, NextPush) for instant alerts';
  }

  String get _iosPermissionText {
    if (_osBlocked == null) return 'Checking notification permission...';
    return _osBlocked!
        ? 'Blocked - Enclavd cannot show alerts'
        : 'Allowed - alerts can appear';
  }

  @override
  Widget build(BuildContext context) {
    final sounds = _soundsEnabled;
    final notifications = _notificationsEnabled;
    return Scaffold(
      appBar: AppBar(title: const Text('App settings')),
      body: SafeArea(
        child: DesktopFrame(
          maxWidth: 680,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const _SectionLabel('Preferences'),
              const SizedBox(height: 6),
              // Material (not Container): ListTile ink splashes need a
              // Material ancestor, and a plain colored Container hides them.
              Material(
                color: context.enclavd.card,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: context.enclavd.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: sounds == null
                    ? const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(
                            child: SizedBox(
                                width: 20,
                                height: 20,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))),
                      )
                    : SwitchListTile(
                        value: sounds,
                        onChanged: _toggleSounds,
                        activeTrackColor: context.enclavd.primaryButton,
                        secondary: FaIcon(FontAwesomeIcons.volumeHigh,
                            color: context.enclavd.link, size: 18),
                        title: const Text('Sound effects'),
                        subtitle: const Text(
                            'Like and action sounds, like on the website'),
                      ),
              ),
              const SizedBox(height: 10),
              Material(
                color: context.enclavd.card,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: context.enclavd.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: notifications == null
                    ? const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(
                            child: SizedBox(
                                width: 20,
                                height: 20,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))),
                      )
                    : SwitchListTile(
                        value: notifications,
                        onChanged: _toggleNotifications,
                        activeTrackColor: context.enclavd.primaryButton,
                        secondary: FaIcon(FontAwesomeIcons.paperPlane,
                            color: context.enclavd.link, size: 18),
                        title: const Text('Message notifications'),
                        subtitle: const Text(
                            'Device notifications with quick reply when '
                            'someone messages you'),
                      ),
              ),
              const SizedBox(height: 10),
              Material(
                color: context.enclavd.card,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: context.enclavd.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: _socialNotificationsEnabled == null
                    ? const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(
                            child: SizedBox(
                                width: 20,
                                height: 20,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))),
                      )
                    : SwitchListTile(
                        value: _socialNotificationsEnabled!,
                        onChanged: _toggleSocialNotifications,
                        activeTrackColor: context.enclavd.primaryButton,
                        secondary: FaIcon(FontAwesomeIcons.solidBell,
                            color: context.enclavd.link, size: 18),
                        title: const Text('Notification alerts'),
                        subtitle: const Text(
                            'Likes, comments and mentions, like on the website'),
                      ),
              ),
              const SizedBox(height: 10),
              Material(
                color: context.enclavd.card,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: context.enclavd.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: _keepAliveEnabled == null
                    ? const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(
                            child: SizedBox(
                                width: 20,
                                height: 20,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))),
                      )
                    : SwitchListTile(
                        value: _keepAliveEnabled!,
                        onChanged: _toggleKeepAlive,
                        activeTrackColor: context.enclavd.primaryButton,
                        secondary: FaIcon(FontAwesomeIcons.bolt,
                            color: context.enclavd.link, size: 18),
                        title: const Text('Live updates while minimized'),
                        subtitle: const Text(
                            'Keep notifications and messages flowing while '
                            'the app is in the background (shows a small '
                            '"Enclavd" notice while active)'),
                      ),
              ),
              if (AnalyticsService.instance != null) ...[
                const SizedBox(height: 10),
                Material(
                  color: context.enclavd.card,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: context.enclavd.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: SwitchListTile(
                    value: _analyticsEnabled ?? true,
                    onChanged: _toggleAnalytics,
                    activeTrackColor: context.enclavd.primaryButton,
                    secondary: FaIcon(FontAwesomeIcons.chartLine,
                        color: context.enclavd.link, size: 18),
                    title: const Text('Usage analytics'),
                    subtitle: const Text(
                        'Share anonymous screen and feature usage so we can '
                        'improve the app. Never message or search text.'),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              // OS-level denial (Android 13+): the toggle can be ON while
              // the system silently drops everything.
              if (notifications == true && _osBlocked == true) ...[
                const SizedBox(height: 10),
                Material(
                  color: context.enclavd.card,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: context.enclavd.warning),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                    child: Row(
                      children: [
                        FaIcon(FontAwesomeIcons.triangleExclamation,
                            color: context.enclavd.warning, size: 16),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text(
                            'Notifications are blocked on this phone',
                            style: TextStyle(fontSize: 13),
                          ),
                        ),
                        TextButton(
                          onPressed: () => MessageNotifications.instance
                              ?.openOsNotificationSettings(),
                          child: Text('Open settings',
                              style: TextStyle(
                                  fontSize: 13, color: context.enclavd.link)),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              if (defaultTargetPlatform == TargetPlatform.iOS) ...[
                const SizedBox(height: 10),
                Material(
                  color: context.enclavd.card,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: context.enclavd.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    leading: FaIcon(FontAwesomeIcons.bell,
                        color: context.enclavd.link, size: 18),
                    title: const Text('iOS notifications'),
                    subtitle: Text(_iosPermissionText,
                        style: const TextStyle(fontSize: 12.5)),
                    trailing: TextButton(
                      onPressed: () => MessageNotifications.instance
                          ?.openOsNotificationSettings(),
                      child: Text('Open',
                          style: TextStyle(
                              fontSize: 13, color: context.enclavd.link)),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              const _SectionLabel('Appearance'),
              const SizedBox(height: 6),
              Material(
                color: context.enclavd.card,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: context.enclavd.border),
                ),
                clipBehavior: Clip.antiAlias,
                // Theme switch applies instantly, so read the live value.
                child: ValueListenableBuilder<bool>(
                  valueListenable: ThemePrefs.lightMode,
                  builder: (context, lightMode, _) => SwitchListTile(
                    value: lightMode,
                    onChanged: _toggleLightMode,
                    activeTrackColor: context.enclavd.primaryButton,
                    secondary: FaIcon(FontAwesomeIcons.sun,
                        color: context.enclavd.link, size: 18),
                    title: const Text('Light mode'),
                    subtitle: const Text('A light color scheme for bright '
                        'environments'),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              // Read-only status row: delivery is auto-resolved at startup.
              Material(
                color: context.enclavd.card,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: context.enclavd.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  leading: FaIcon(FontAwesomeIcons.towerBroadcast,
                      color: context.enclavd.link, size: 18),
                  title: const Text('Push delivery'),
                  subtitle: Text(_deliveryModeText,
                      style: const TextStyle(fontSize: 12.5)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        color: context.enclavd.textSecondary,
        fontSize: 12,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.4,
      ),
    );
  }
}
