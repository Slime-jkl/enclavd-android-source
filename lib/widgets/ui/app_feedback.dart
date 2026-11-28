import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// One vocabulary for touch feedback.
///
/// Buttons that build their own surface ([AppButton] and friends) call
/// [tap] explicitly; everything Material-backed goes through
/// [HapticSplashFactory], so a press is acknowledged the same way no
/// matter which control started it.
class AppHaptics {
  const AppHaptics._();

  /// A firm, short tap - the feedback the See thread button has always
  /// used. This is the app's default for buttons, tabs and avatars.
  static void tap() {
    HapticFeedback.lightImpact();
  }

  /// A lighter tick for selection changes (checkboxes, pickers).
  static void select() {
    HapticFeedback.selectionClick();
  }
}

/// Ink factory that pairs the ripple with a light haptic on touch-down.
///
/// Wired into [ThemeData.splashFactory] so ordinary IconButtons, ListTiles,
/// FloatingActionButtons and TextButtons feel like [AppButton] without every
/// call site opting in. Widgets that draw their own pressed state (AppButton)
/// use [NoSplash] and fire [AppHaptics.tap] themselves, so a press never
/// vibrates twice.
class HapticSplashFactory extends InteractiveInkFeatureFactory {
  const HapticSplashFactory();

  @override
  InteractiveInkFeature create({
    required MaterialInkController controller,
    required RenderBox referenceBox,
    required Offset position,
    required Color color,
    required TextDirection textDirection,
    bool containedInkWell = false,
    RectCallback? rectCallback,
    BorderRadius? borderRadius,
    ShapeBorder? customBorder,
    double? radius,
    VoidCallback? onRemoved,
  }) {
    AppHaptics.tap();
    return InkRipple(
      controller: controller,
      referenceBox: referenceBox,
      position: position,
      color: color,
      textDirection: textDirection,
      containedInkWell: containedInkWell,
      rectCallback: rectCallback,
      borderRadius: borderRadius,
      customBorder: customBorder,
      radius: radius,
      onRemoved: onRemoved,
    );
  }
}
