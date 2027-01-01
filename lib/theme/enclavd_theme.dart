import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:shared_preferences/shared_preferences.dart';

import '../widgets/ui/app_feedback.dart';
import '../widgets/ui/app_motion.dart';

/// Design tokens for one brightness, ported 1:1 from the website's
/// Tailwind tokens (public_html/input.css + config/ranks.php +
/// components/personality_badge.php). The inline comments on each color
/// name the source class. Every widget reads colors through
/// Theme.of(context).extension<EnclavdPalette>(), so flipping between the
/// dark and light instances repaints the whole app.
@immutable
class EnclavdPalette extends ThemeExtension<EnclavdPalette> {
  const EnclavdPalette({
    required this.background,
    required this.card,
    required this.cardSecondary,
    required this.surfaceRaised,
    required this.border,
    required this.divider,
    required this.textPrimary,
    required this.textSecondary,
    required this.link,
    required this.primaryButton,
    required this.primaryButtonHover,
    required this.primaryButtonText,
    required this.likeActive,
    required this.igniteActive,
    required this.warning,
    required this.error,
    required this.rankNameColors,
    required this.personalityGroupColors,
    this.isLight = false, // light surfaces re-tune server hex accents
  });

  final Color background; // page bg (gray-950 / gray-200)
  final Color card; // card + drawer (gray-900 / gray-100)
  final Color cardSecondary; // chips, secondary fills (gray-800 / gray-200)
  final Color surfaceRaised; // sheets + dialogs (gray-800 / white)
  final Color border; // card borders (gray-800 / gray-300)
  final Color divider; // hairline dividers (gray-700 / gray-300)
  final Color textPrimary; // body + headings (white / gray-900)
  final Color textSecondary; // secondary text (gray-400 / gray-600)
  final Color link; // links + icon accents (blue-400 / blue-700)
  final Color primaryButton; // button fill (blue-500 / blue-600)
  final Color primaryButtonHover; // donate hover (blue-400 / blue-700)
  final Color primaryButtonText; // button label (gray-900 / white)
  final Color likeActive; // red-400 / red-600
  final Color igniteActive; // orange-400 / orange-600 (the lit fire)
  final Color warning; // yellow-400 / amber-700
  final Color error; // red-400 / red-600

  /// Rank -> name color (config/ranks.php `name_color`). The light map
  /// steps 400-level accents down to 600/700s so names keep contrast on
  /// light cards.
  final Map<String, Color> rankNameColors;

  /// Personality group (NT/NF/SF/ST) accent, 600s on dark, 700s on light.
  final Map<String, Color> personalityGroupColors;

  /// True for the light instance; see [accentGlyph].
  final bool isLight;

  static const dark = EnclavdPalette(
    background: Color(0xFF030712), // gray-950
    card: Color(0xFF111827), // gray-900
    cardSecondary: Color(0xFF1F2937), // gray-800
    surfaceRaised: Color(0xFF1F2937), // gray-800
    border: Color(0xFF1F2937), // gray-800
    divider: Color(0xFF374151), // gray-700
    textPrimary: Color(0xFFFFFFFF),
    textSecondary: Color(0xFF9CA3AF), // gray-400
    link: Color(0xFF60A5FA), // blue-400
    primaryButton: Color(0xFF3B82F6), // blue-500
    primaryButtonHover: Color(0xFF60A5FA), // blue-400
    primaryButtonText: Color(0xFF111827), // gray-900
    likeActive: Color(0xFFF87171), // red-400
    igniteActive: Color(0xFFFB923C), // orange-400
    warning: Color(0xFFFACC15), // yellow-400
    error: Color(0xFFEF4444), // red-500
    rankNameColors: {
      // Staff ranks use the site's purple accent (name_color).
      'SysOp': Color(0xFFE9D5FF), // purple-200
      'Admin': Color(0xFFE9D5FF), // purple-200
      'Officer': Color(0xFFD8B4FE), // purple-300
      'Custodian': Color(0xFFD8B4FE), // purple-300
      // Community ladder: a five-step gray intensity from Newcomer to Apex.
      'Founding Member': Color(0xFFF3F4F6), // gray-100
      'Apex': Color(0xFFFFFFFF), // white
      'Pillar': Color(0xFFE5E7EB), // gray-200
      'Sage': Color(0xFFD1D5DB), // gray-300
      'Member': Color(0xFF9CA3AF), // gray-400
      'Newcomer': Color(0xFF6B7280), // gray-500
      'Obsolete': Color(0xFF4B5563), // gray-600 (line-through in CSS)
      'Blocked': Color(0xFF4B5563), // gray-600 (line-through in CSS)
    },
    personalityGroupColors: {
      'NT': Color(0xFFC026D3), // fuchsia-600
      'NF': Color(0xFFD97706), // amber-600
      'SF': Color(0xFFDC2626), // red-600
      'ST': Color(0xFF2563EB), // blue-600
    },
  );

  static const light = EnclavdPalette(
    // Light ladder steps one rung lower than the old white-on-gray-100
    // scheme so cards (gray-100) separate from the page (gray-200):
    // less total white, defined edges, no pure white anywhere.
    background: Color(0xFFE5E7EB), // gray-200
    card: Color(0xFFF3F4F6), // gray-100
    cardSecondary: Color(0xFFE5E7EB), // gray-200
    surfaceRaised: Color(0xFFFFFFFF), // white (raised overlays)
    border: Color(0xFFD1D5DB), // gray-300
    divider: Color(0xFFD1D5DB), // gray-300
    textPrimary: Color(0xFF111827), // gray-900
    textSecondary: Color(0xFF4B5563), // gray-600
    link: Color(0xFF1D4ED8), // blue-700
    primaryButton: Color(0xFF2563EB), // blue-600 (white label ~5:1)
    primaryButtonHover: Color(0xFF1D4ED8), // blue-700
    primaryButtonText: Color(0xFFFFFFFF), // white
    likeActive: Color(0xFFDC2626), // red-600
    igniteActive: Color(0xFFEA580C), // orange-600
    warning: Color(0xFFB45309), // amber-700
    error: Color(0xFFEF4444), // red-500
    rankNameColors: {
      // Same ladder as dark, stepped down for contrast on gray-100 cards.
      'SysOp': Color(0xFF7E22CE), // purple-700
      'Admin': Color(0xFF7E22CE), // purple-700
      'Officer': Color(0xFF6B21A8), // purple-800
      'Custodian': Color(0xFF6B21A8), // purple-800
      'Founding Member': Color(0xFF111827), // gray-900
      'Apex': Color(0xFF030712), // gray-950
      'Pillar': Color(0xFF111827), // gray-900
      'Sage': Color(0xFF1F2937), // gray-800
      'Member': Color(0xFF4B5563), // gray-600
      'Newcomer': Color(0xFF6B7280), // gray-500
      'Obsolete': Color(0xFF6B7280), // gray-500 (line-through in CSS)
      'Blocked': Color(0xFF6B7280), // gray-500 (line-through in CSS)
    },
    personalityGroupColors: {
      'NT': Color(0xFFA21CAF), // fuchsia-700
      'NF': Color(0xFFB45309), // amber-700
      'SF': Color(0xFFB91C1C), // red-700
      'ST': Color(0xFF1D4ED8), // blue-700
    },
    isLight: true,
  );

  /// The palette the current context paints with. Falls back to dark for
  /// bare test harnesses that never mount the Enclavd theme (the old
  /// static colors behaved the same way).
  static EnclavdPalette of(BuildContext context) =>
      Theme.of(context).extension<EnclavdPalette>() ?? dark;

  /// Light-mode soft shadow for raised overlays (sheets/dialogs). Dark mode
  /// raises by surface step instead of a shadow.
  static const List<BoxShadow> elevation1 = [
    BoxShadow(
      color: Color(0x0D111827), // rgba(17,24,39,.05)
      offset: Offset(0, 1),
      blurRadius: 2,
    ),
    BoxShadow(
      color: Color(0x14111827), // rgba(17,24,39,.08)
      offset: Offset(0, 4),
      blurRadius: 14,
    ),
  ];

  Color rankName(String rank) =>
      rankNameColors[rank] ?? rankNameColors['Member']!;

  /// Resolves an author's rank color, preferring the raw `rank` field and
  /// falling back to the Tailwind `name_color` class for older payloads.
  Color rankNameFor(String rank, String cssClass) =>
      rank.isEmpty ? rankNameFromCss(cssClass) : rankName(rank);

  /// Avatar ring color from config/ranks.php's avatar_border, distinct from
  /// the name color. The site ships the ladder's -500/-600 shades on dark;
  /// light cards need the slightly darker ladder so the ring stays visible.
  Color rankAvatarBorder(String rank) {
    if (isLight) {
      return switch (rank) {
        'SysOp' ||
        'Admin' ||
        'Custodian' =>
          const Color(0xFF9333EA), // purple-600
        'Officer' => const Color(0xFF7E22CE), // purple-700
        'Founding Member' => const Color(0xFF6B7280), // gray-500
        'Apex' => const Color(0xFF374151), // gray-700
        'Pillar' => const Color(0xFF4B5563), // gray-600
        'Sage' => const Color(0xFF9CA3AF), // gray-400
        'Newcomer' => const Color(0xFF9CA3AF), // gray-400
        'Obsolete' || 'Blocked' => const Color(0xFFD1D5DB), // gray-300
        _ => const Color(0xFF9CA3AF), // gray-400 (Member)
      };
    }
    return switch (rank) {
      'SysOp' ||
      'Admin' ||
      'Custodian' =>
        const Color(0xFFA855F7), // purple-500
      'Officer' => const Color(0xFF7E22CE), // purple-700
      'Founding Member' => const Color(0xFF9CA3AF), // gray-400
      'Apex' => const Color(0x80FFFFFF), // white/50
      'Pillar' => const Color(0xFF6B7280), // gray-500
      'Sage' => const Color(0xFF4B5563), // gray-600
      'Newcomer' => const Color(0xFF374151), // gray-700
      'Obsolete' || 'Blocked' => const Color(0xFF1F2937), // gray-800
      _ => const Color(0xFF4B5563), // gray-600 (Member)
    };
  }

  /// Maps the server's Tailwind name_color class to our palette. Prefer the
  /// raw `rank` field; this is the fallback for older payloads. Banned
  /// authors come through as `text-gray-600 line-through ...`.
  Color rankNameFromCss(String cssClass) {
    if (cssClass.contains('line-through')) return rankName('Blocked');
    if (cssClass.contains('purple-300')) return rankName('Officer');
    if (cssClass.contains('purple')) return rankName('SysOp');
    if (cssClass.contains('white')) return rankName('Apex');
    if (cssClass.contains('gray-100')) return rankName('Founding Member');
    if (cssClass.contains('gray-200')) return rankName('Pillar');
    if (cssClass.contains('gray-300')) return rankName('Sage');
    if (cssClass.contains('gray-500')) return rankName('Newcomer');
    if (cssClass.contains('gray-600')) return rankName('Obsolete');
    if (cssClass.contains('gray') || cssClass.contains('neutral')) {
      return rankName('Member');
    }
    // Legacy classes from before the rank ladder rework.
    if (cssClass.contains('red')) return rankName('Admin');
    if (cssClass.contains('blue')) return rankName('Officer');
    if (cssClass.contains('yellow')) return rankName('Founding Member');
    return rankName('Member');
  }

  /// Personality type -> group accent. A type like INTJ colors from its
  /// 2nd + 3rd letters (NT), matching the site's badge groups.
  Color? personalityColor(String? type) {
    if (type == null || type.length != 4) return null;
    final t = type.toUpperCase();
    return personalityGroupColors[t.substring(1, 3)];
  }

  /// Server hex accents (domain colors, poll colors) are tuned for the
  /// site's dark theme. On light surfaces a pale color - the grays above
  /// all - is washed toward the ink until the glyph holds ~3:1 against a
  /// light card; dark surfaces pass the raw color through.
  Color accentGlyph(Color raw) {
    if (!isLight || raw.computeLuminance() <= 0.22) return raw;
    var c = raw;
    for (var i = 0; i < 6 && c.computeLuminance() > 0.22; i++) {
      c = Color.lerp(c, Colors.black, 0.25)!;
    }
    return c;
  }

  @override
  EnclavdPalette copyWith({
    Color? background,
    Color? card,
    Color? cardSecondary,
    Color? surfaceRaised,
    Color? border,
    Color? divider,
    Color? textPrimary,
    Color? textSecondary,
    Color? link,
    Color? primaryButton,
    Color? primaryButtonHover,
    Color? primaryButtonText,
    Color? likeActive,
    Color? igniteActive,
    Color? warning,
    Color? error,
    Map<String, Color>? rankNameColors,
    Map<String, Color>? personalityGroupColors,
  }) {
    return EnclavdPalette(
      background: background ?? this.background,
      card: card ?? this.card,
      cardSecondary: cardSecondary ?? this.cardSecondary,
      surfaceRaised: surfaceRaised ?? this.surfaceRaised,
      border: border ?? this.border,
      divider: divider ?? this.divider,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      link: link ?? this.link,
      primaryButton: primaryButton ?? this.primaryButton,
      primaryButtonHover: primaryButtonHover ?? this.primaryButtonHover,
      primaryButtonText: primaryButtonText ?? this.primaryButtonText,
      likeActive: likeActive ?? this.likeActive,
      igniteActive: igniteActive ?? this.igniteActive,
      warning: warning ?? this.warning,
      error: error ?? this.error,
      rankNameColors: rankNameColors ?? this.rankNameColors,
      personalityGroupColors:
          personalityGroupColors ?? this.personalityGroupColors,
      isLight: isLight,
    );
  }

  @override
  EnclavdPalette lerp(ThemeExtension<EnclavdPalette>? other, double t) {
    if (other is! EnclavdPalette) return this;
    // The maps hold semantic accents; swap them as a unit at the midpoint
    // instead of lerping each entry.
    final maps = t < 0.5 ? this : other;
    return EnclavdPalette(
      background: Color.lerp(background, other.background, t)!,
      card: Color.lerp(card, other.card, t)!,
      cardSecondary: Color.lerp(cardSecondary, other.cardSecondary, t)!,
      surfaceRaised: Color.lerp(surfaceRaised, other.surfaceRaised, t)!,
      border: Color.lerp(border, other.border, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      link: Color.lerp(link, other.link, t)!,
      primaryButton: Color.lerp(primaryButton, other.primaryButton, t)!,
      primaryButtonHover:
          Color.lerp(primaryButtonHover, other.primaryButtonHover, t)!,
      primaryButtonText:
          Color.lerp(primaryButtonText, other.primaryButtonText, t)!,
      likeActive: Color.lerp(likeActive, other.likeActive, t)!,
      igniteActive: Color.lerp(igniteActive, other.igniteActive, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      error: Color.lerp(error, other.error, t)!,
      rankNameColors: maps.rankNameColors,
      personalityGroupColors: maps.personalityGroupColors,
      isLight: t < 0.5 ? isLight : other.isLight,
    );
  }
}

/// Shorthand: `context.enclavd.background` instead of digging the
/// extension out of the theme.
extension EnclavdThemeContext on BuildContext {
  EnclavdPalette get enclavd => EnclavdPalette.of(this);
}

/// Persisted brightness choice. Dark matches the site, so it is the
/// default; the notifier drives the MaterialApp rebuild on switch.
class ThemePrefs {
  ThemePrefs._();

  static const lightModeKey = 'light_mode';

  /// Live value. Read once at startup, then flipped by the settings row.
  static final lightMode = ValueNotifier<bool>(false);

  /// Loads the stored choice before runApp so the first frame is right.
  static Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    lightMode.value = prefs.getBool(lightModeKey) ?? false;
  }

  /// Applies immediately and persists.
  static Future<void> setLightMode(bool value) async {
    lightMode.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(lightModeKey, value);
  }
}

/// The app's page transition: a short horizontal settle that matches the
/// motion used inside screens, instead of the platform defaults (which are
/// slower and differ between Android and iOS).
class AppPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppPageTransitionsBuilder();

  @override
  Duration get transitionDuration => AppMotion.normal;

  @override
  Duration get reverseTransitionDuration => AppMotion.fast;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final incoming = CurvedAnimation(
      parent: animation,
      curve: AppMotion.enter,
      reverseCurve: AppMotion.exit,
    );
    final outgoing = CurvedAnimation(
      parent: secondaryAnimation,
      curve: AppMotion.enter,
      reverseCurve: AppMotion.exit,
    );
    return SlideTransition(
      // The covered page steps back a little instead of sitting still, which
      // makes the stack feel physical at short durations.
      position: Tween<Offset>(
        begin: Offset.zero,
        end: const Offset(-0.05, 0),
      ).animate(outgoing),
      child: FadeTransition(
        opacity: incoming,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.06, 0),
            end: Offset.zero,
          ).animate(incoming),
          child: child,
        ),
      ),
    );
  }
}

/// Builds the theme for one brightness. `buildEnclavdTheme()` (no args)
/// keeps meaning "the dark design" for tests and callers that predate the
/// light mode.
ThemeData buildEnclavdTheme({bool light = false}) {
  final pal = light ? EnclavdPalette.light : EnclavdPalette.dark;
  final base = ThemeData(
    brightness: light ? Brightness.light : Brightness.dark,
    scaffoldBackgroundColor: pal.background,
    fontFamily: 'Montserrat',
    // Every Material-backed press gets the same short tick as AppButton.
    splashFactory: const HapticSplashFactory(),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: <TargetPlatform, PageTransitionsBuilder>{
        TargetPlatform.android: AppPageTransitionsBuilder(),
        // Keep the platform's interactive back-swipe where users expect it.
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.windows: AppPageTransitionsBuilder(),
        TargetPlatform.linux: AppPageTransitionsBuilder(),
        TargetPlatform.fuchsia: AppPageTransitionsBuilder(),
      },
    ),
    colorScheme: light
        ? const ColorScheme.light(
            // White label on the deeper blue-600 fill; scheme-primary
            // widgets (FilledButton defaults, switches, checks) inherit.
            primary: Color(0xFF2563EB), // blue-600
            onPrimary: Color(0xFFFFFFFF), // white
            secondary: Color(0xFF1D4ED8), // blue-700
            surface: Color(0xFFF3F4F6), // gray-100 (cards)
            error: Color(0xFFEF4444), // red-500
          )
        : const ColorScheme.dark(
            primary: Color(0xFF3B82F6), // blue-500
            onPrimary: Color(0xFF111827), // gray-900
            secondary: Color(0xFF60A5FA), // blue-400
            surface: Color(0xFF111827), // gray-900
            error: Color(0xFFEF4444), // red-500
          ),
    extensions: [pal],
  );

  return base.copyWith(
    // One back affordance everywhere: a slim chevron instead of the
    // stock Material arrow (iOS-style, also used as the app's "back" look).
    actionIconTheme: ActionIconThemeData(
      backButtonIconBuilder: (context) => FaIcon(
        FontAwesomeIcons.chevronLeft,
        size: 18,
        color: pal.textPrimary,
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: pal.background,
      elevation: 0,
      foregroundColor: pal.textPrimary,
      centerTitle: false,
      // Dark theme wants light status-bar icons and vice versa.
      systemOverlayStyle:
          light ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light,
    ),
    cardTheme: CardThemeData(
      color: pal.card,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16), // rounded-2xl
        side: BorderSide(color: pal.border, width: 1),
      ),
      margin: const EdgeInsets.only(bottom: 32),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: pal.primaryButton,
        foregroundColor: pal.primaryButtonText,
        disabledBackgroundColor: pal.primaryButton.withValues(alpha: 0.5),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8), // rounded-lg
        ),
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 14),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: pal.link,
        textStyle: const TextStyle(fontWeight: FontWeight.w500),
      ),
    ),
    // Inputs sit a step below their card: gray-950 on gray-900 cards,
    // gray-200 on gray-100 cards, so fields read as recessed.
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: pal.background,
      hintStyle: TextStyle(color: pal.textSecondary),
      labelStyle: TextStyle(color: pal.textSecondary),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: pal.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: pal.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: pal.link, width: 2),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: pal.divider,
      thickness: 1,
    ),
    // Toasts are app surfaces too: dark rounded bar with a hairline border
    // instead of Material's light inverse-surface default.
    snackBarTheme: SnackBarThemeData(
      backgroundColor: pal.cardSecondary,
      contentTextStyle: base.textTheme.bodyMedium?.copyWith(
        color: pal.textPrimary,
        fontSize: 13,
      ),
      actionTextColor: pal.link,
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: pal.border),
      ),
    ),
    textTheme: base.textTheme.apply(
      bodyColor: pal.textPrimary,
      displayColor: pal.textPrimary,
    ),
  );
}
