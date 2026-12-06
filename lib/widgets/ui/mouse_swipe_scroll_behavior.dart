import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// A [MaterialScrollBehavior] that lets a mouse drag a scrollable.
///
/// Flutter's default drag devices cover touch, stylus and trackpad but not
/// [PointerDeviceKind.mouse], so on desktop a [PageView] can only be advanced
/// with the wheel or a trackpad — holding the left mouse button and dragging
/// does nothing. This behavior adds mouse drags while leaving wheel scrolling,
/// scrollbars and overscroll behaviour untouched.
class MouseSwipeScrollBehavior extends MaterialScrollBehavior {
  const MouseSwipeScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
        ...super.dragDevices,
        PointerDeviceKind.mouse,
      };
}
