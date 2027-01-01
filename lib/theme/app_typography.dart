import 'package:flutter/painting.dart';

/// Shared type scale.
///
/// Heading levels match the website's, so screens reuse one deliberate size
/// instead of hand-rolling another "big bold" style. Colour is applied by the
/// caller from the active palette.
///
/// Semantic tiers (see DESIGN.md §3): display 23 · title 20 · subtitle 17 ·
/// headline 15 · body 14 · secondary 13 · meta 12 · caption 11 · micro 10,
/// plus the intentional exceptions (9 pinning/stat label, 22 personality
/// badge). Size is the primary hierarchy signal; weight and colour reinforce.
abstract final class AppTypography {
  /// Display: splash user name.
  static const display = TextStyle(
    fontSize: 23,
    fontWeight: FontWeight.w700,
    height: 1.1,
    letterSpacing: -0.6,
  );

  /// H3: auth headlines and section titles. Deliberately smaller than the
  /// brand mark so the logo stays the loudest thing on a signed-out screen.
  static const h3 = TextStyle(
    fontSize: 20,
    fontWeight: FontWeight.w700,
    height: 1.25,
    letterSpacing: -0.4,
  );

  /// Subtitle: sheet / dialog titles.
  static const subtitle = TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w600,
  );

  /// Headline: article titles, chat message text.
  static const headline = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w600,
    height: 1.25,
  );

  /// Body: post & comment reading size.
  static const body = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w400,
    height: 1.45,
  );

  /// Body strong: medium button label, input text, error message.
  static const bodyStrong = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w600,
  );

  /// Secondary: author / comment name, segmented tab, link button.
  static const secondary = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w500,
  );

  /// Meta: small/xs button, subtitle, activity body, option description.
  static const meta = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w500,
  );

  /// Caption: timestamp, quote title, hints.
  static const caption = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w500,
  );

  /// Micro: nav bar label, section label, rank badge, chip.
  static const micro = TextStyle(
    fontSize: 10,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.1,
  );

  /// Pinning / stat micro-label exception.
  static const microLabel = TextStyle(
    fontSize: 9,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.6,
  );

  /// Personality type badge exception.
  static const personalityBadge = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.2,
  );
}
