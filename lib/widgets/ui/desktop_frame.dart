import 'package:flutter/material.dart';

/// Centres a phone-shaped page in the window once there is room for it.
///
/// Desktop screens that are just a vertical list (settings, forms, legal
/// text) read badly at full width, so they keep their layout and simply stop
/// stretching past [maxWidth]. Below [breakpoint] this is a no-op and the
/// child gets the whole width exactly as on a phone.
class DesktopFrame extends StatelessWidget {
  const DesktopFrame({
    super.key,
    required this.child,
    this.maxWidth = 760,
    this.breakpoint = 700,
  });

  final Widget child;
  final double maxWidth;
  final double breakpoint;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    if (width < breakpoint) return child;
    return Center(
      child: SizedBox(
        width: width < maxWidth ? width : maxWidth,
        height: double.infinity,
        child: child,
      ),
    );
  }
}
