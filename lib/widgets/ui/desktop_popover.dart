import 'package:flutter/material.dart';

import '../../theme/enclavd_theme.dart';

/// Which edge of the anchor the panel lines up with.
enum PopoverAlign { start, end }

/// Shows [child] in a floating panel pinned under the widget owning
/// [anchorKey].
///
/// Desktop replacement for a full-screen route: menus and notification lists
/// pop out of the control that opened them instead of covering the content,
/// and dismiss on a tap outside or Escape.
Future<void> showDesktopPopover({
  required BuildContext context,
  required GlobalKey anchorKey,
  required Widget child,
  double width = 320,
  double maxHeight = 560,
  PopoverAlign align = PopoverAlign.end,
}) async {
  final anchorBox = anchorKey.currentContext?.findRenderObject();
  final overlayBox = Overlay.of(context).context.findRenderObject();
  if (anchorBox is! RenderBox || overlayBox is! RenderBox) return;

  final bounds = overlayBox.size;
  final origin = anchorBox.localToGlobal(Offset.zero, ancestor: overlayBox);
  final panelWidth = width.clamp(220.0, bounds.width - 24.0);
  final left = (align == PopoverAlign.end
          ? origin.dx + anchorBox.size.width - panelWidth
          : origin.dx)
      .clamp(12.0, bounds.width - panelWidth - 12.0);
  final top = origin.dy + anchorBox.size.height + 6;
  final panelHeight = (bounds.height - top - 16).clamp(180.0, maxHeight);

  final palette = context.enclavd;
  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.black.withValues(alpha: 0.18),
    transitionDuration: const Duration(milliseconds: 130),
    pageBuilder: (dialogContext, _, __) => Stack(
      children: [
        Positioned(
          left: left,
          top: top,
          width: panelWidth,
          height: panelHeight,
          child: Material(
            color: palette.card,
            elevation: 18,
            shadowColor: Colors.black87,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: palette.border),
              ),
              child: child,
            ),
          ),
        ),
      ],
    ),
    transitionBuilder: (dialogContext, animation, _, page) {
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOut);
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, -0.015),
            end: Offset.zero,
          ).animate(curved),
          child: page,
        ),
      );
    },
  );
}
