import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:home_widget/home_widget.dart';

import '../api/api_client.dart';
import '../api/auth_service.dart';
import '../main.dart';
import '../services/cached_user.dart';
import '../services/notification_taps.dart';
import '../theme/enclavd_theme.dart';
import '../widgets/error_view.dart';
import '../widgets/splash_user_card.dart';
import '../widgets/ui/app_motion.dart';
import 'ban_screen.dart';
import 'feed_screen.dart';
import 'login_screen.dart';
import 'maintenance_screen.dart';
import 'quote_settings_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key, this.cachedUser});

  /// Identity persisted by the last signed-in session. When present the
  /// splash greets the member instead of showing a bare logo.
  final CurrentUser? cachedUser;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  /// Long enough to actually read the member card on a fast boot. The gate
  /// still decides where the app opens; this only controls how long the card
  /// stays up once it has painted.
  static const Duration _minCardTime = Duration(milliseconds: 5000);

  /// Let the card paint and finish its entrance before any boot work starts,
  /// so the personalized surface is not competing with the first network
  /// calls for frames.
  static const Duration _cardSettle = Duration(milliseconds: 480);

  String? _error;
  DateTime? _cardShownAt;
  bool _navigating = false;

  @override
  void initState() {
    super.initState();
    // Start after the first frame: the card itself must be on screen before
    // services are created, and the minimum read time is measured from the
    // moment it is actually visible.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _cardShownAt = DateTime.now();
      if (widget.cachedUser == null) {
        _bootstrap();
        return;
      }
      Future<void>.delayed(_cardSettle, () {
        if (!mounted) return;
        _bootstrap();
      });
    });
  }

  Future<void> _bootstrap() async {
    // AppServices.create() already restored the jar; build services here so
    // a fresh instance is used after retry.
    final services = await AppServices.create();
    if (!mounted) return;

    if (!services.apiClient.hasSession) {
      // No session means a stale card must not linger; drop it before the
      // login route so the next boot starts clean.
      unawaited(CachedUserStore.clear());
      await _finish(LoginScreen.routeName, holdForCard: false);
      return;
    }

    try {
      final user = await services.auth.me();
      if (!mounted) return;
      if (user != null) {
        // Post-login gate: banned -> ban screen, maintenance without an
        // allowed rank -> maintenance screen, otherwise the feed.
        switch (await resolveGate(user, services.siteConfig)) {
          case Gate.ban:
            await _finish(BanScreen.routeName);
            return;
          case Gate.maintenance:
            await _finish(MaintenanceScreen.routeName);
            return;
          case Gate.feed:
            await _finish(FeedScreen.routeName);
            await _maybeOpenQuoteSettings();
            // A tap that cold-started the app finishes here, once there is
            // a session and a navigator to push onto.
            await NotificationTaps.resolvePending();
            return;
        }
      } else {
        await services.apiClient.clearSession();
        unawaited(CachedUserStore.clear());
        await _finish(LoginScreen.routeName, holdForCard: false);
      }
    } catch (e, st) {
      debugPrint('splash: bootstrap failed: ${e.runtimeType}: $e | api=${e is ApiException} status=${e is ApiException ? e.status : '-'}\n$st');
      if (!mounted) return;
      setState(() => _error = '${friendlyErrorText(e)} | ${e.runtimeType}: $e');
    }
  }

  /// Leaves the splash with a fade. When the member's card is visible, the
  /// route change waits for the remaining minimum read time first so the
  /// card never flashes by unread on a fast connection.
  Future<void> _finish(String route, {bool holdForCard = true}) async {
    if (_navigating) return;
    _navigating = true;
    if (holdForCard && widget.cachedUser != null) {
      final shownAt = _cardShownAt ?? DateTime.now();
      final elapsed = DateTime.now().difference(shownAt);
      if (elapsed < _minCardTime) {
        await Future<void>.delayed(_minCardTime - elapsed);
      }
    }
    if (!mounted) return;
    Navigator.of(context).pushReplacement(_fadeRoute(route));
  }

  Route<void> _fadeRoute(String name) {
    final page = switch (name) {
      LoginScreen.routeName => const LoginScreen(),
      BanScreen.routeName => const BanScreen(),
      MaintenanceScreen.routeName => const MaintenanceScreen(),
      _ => const FeedScreen(),
    };
    return PageRouteBuilder<void>(
      settings: RouteSettings(name: name),
      transitionDuration: AppMotion.slow,
      reverseTransitionDuration: AppMotion.fast,
      pageBuilder: (context, animation, secondaryAnimation) => page,
      transitionsBuilder: (context, animation, secondaryAnimation, child) =>
          FadeTransition(
        opacity:
            CurvedAnimation(parent: animation, curve: AppMotion.emphasized),
        child: child,
      ),
    );
  }

  Future<void> _maybeOpenQuoteSettings() async {
    var wantsQuote = QuoteDeepLink.pending;
    if (!wantsQuote) {
      try {
        final launch = await HomeWidget.initiallyLaunchedFromHomeWidget();
        wantsQuote =
            launch != null && launch.toString().contains('quote-settings');
      } catch (_) {
        // home_widget unavailable (tests): nothing to resolve.
      }
    }
    if (!wantsQuote) return;
    QuoteDeepLink.consume();
    final nav = navigatorKey.currentState;
    if (nav != null && nav.mounted) {
      nav.push(
          MaterialPageRoute<void>(builder: (_) => const QuoteSettingsScreen()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    if (_error != null) {
      return _chrome(
        Scaffold(
          body: ErrorView(
            message: _error!,
            onRetry: () {
              if (_navigating) return;
              setState(() => _error = null);
              _cardShownAt = DateTime.now();
              _bootstrap();
            },
          ),
        ),
      );
    }
    final user = widget.cachedUser;
    if (user == null) return _brandLoading(palette);

    final rankColor = palette.rankName(user.rank);
    return _chrome(
      Scaffold(
        backgroundColor: palette.background,
        body: Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0, -0.45),
                      radius: 1.05,
                      colors: [
                        rankColor.withValues(
                            alpha: palette.isLight ? 0.10 : 0.18),
                        palette.background,
                      ],
                      stops: const [0, 0.62],
                    ),
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Welcome back',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: palette.textPrimary,
                          fontSize: 26,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.4,
                        ),
                      ),
                      const SizedBox(height: 24),
                      TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: 1),
                        duration: AppMotion.reduced(context)
                            ? Duration.zero
                            : AppMotion.slow,
                        curve: AppMotion.enter,
                        builder: (context, t, child) => Opacity(
                          opacity: t,
                          child: Transform.translate(
                            offset: Offset(0, 14 * (1 - t)),
                            child: child,
                          ),
                        ),
                        child: SplashUserCard(user: user),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The launch theme leaves dark status-bar icons behind; the splash paints
  /// its own dark (or light) surface, so pin the matching overlay style.
  Widget _chrome(Widget child) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: Theme.of(context).brightness == Brightness.light
          ? SystemUiOverlayStyle.dark
          : SystemUiOverlayStyle.light,
      child: child,
    );
  }

  Widget _brandLoading(EnclavdPalette palette) {
    final light = Theme.of(context).brightness == Brightness.light;
    return _chrome(
      Scaffold(
        backgroundColor: palette.background,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                light
                    ? 'assets/images/quote-widget-logo-dark.png'
                    : 'assets/images/default-logo.png',
                height: 58,
              ),
              const SizedBox(height: 28),
              // No "Loading..." copy: the spinner alone says the app is
              // working, and this path only appears before the first session
              // has ever been cached.
              RepaintBoundary(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
