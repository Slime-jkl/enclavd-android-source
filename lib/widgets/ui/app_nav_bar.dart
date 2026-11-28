import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import '../../theme/enclavd_theme.dart';
import 'app_feedback.dart';
import 'app_motion.dart';

/// One server-driven destination in [AppNavBar].
class AppNavDestination {
  const AppNavDestination({required this.icon, required this.label});

  final FaIconData icon;
  final String label;
}

/// The app's bottom navigation.
///
/// Feed-style destinations and the signed-in member's avatar share the bar
/// as equal slots, so the row stays evenly spaced from edge to edge (no
/// lopsided gutter when there is no matching item on the other side). The
/// selected slot is marked by a small glowing accent pip that slides along
/// the bar plus a coloured, semibold icon and label - no container, border
/// or raised capsule. The avatar slot shows the member's rank colour and
/// acts as the profile destination instead of a passive account button.
class AppNavBar extends StatelessWidget {
  const AppNavBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.avatar,
    required this.profileLabel,
    required this.profileColor,
    required this.onProfileTap,
    this.badges = const <int>{},
  });

  final List<AppNavDestination> destinations;

  /// Index into [destinations]; `destinations.length` means the profile tab.
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final Widget avatar;

  /// The member's username, shown under the avatar (ellipsised when long).
  final String profileLabel;

  /// The member's rank colour, used for the username.
  final Color profileColor;

  final VoidCallback onProfileTap;

  /// Indices whose destination should show an unread dot.
  final Set<int> badges;

  static const double _barHeight = 60;
  static const double _pipWidth = 18;
  static const double _pipHeight = 3;

  /// Distance from the bottom of the bar to the pip.
  static const double _pipBottom = 6;

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final reduceMotion = AppMotion.reduced(context);
    final selectedSlot = math.max(
      0,
      math.min(selectedIndex, destinations.length),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.background,
        border: Border(
          top: BorderSide(
            color: palette.divider.withValues(
              alpha: palette.isLight ? 0.7 : 0.55,
            ),
          ),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: SizedBox(
          height: _barHeight,
          child: LayoutBuilder(
            builder: (context, constraints) {
              // Destinations + the profile share the bar equally.
              final slotCount = destinations.length + 1;
              final slotWidth = constraints.maxWidth / slotCount;
              // Centre of the selected item, in bar coordinates.
              final selectedCenter = slotWidth * (selectedSlot + 0.5);
              return Stack(
                fit: StackFit.expand,
                children: [
                  // A thin accent pip under the active destination. It is the
                  // only "container": no filled capsule, no outline.
                  AnimatedPositioned(
                    key: const ValueKey('nav-active-pip'),
                    duration: reduceMotion ? Duration.zero : AppMotion.normal,
                    curve: AppMotion.emphasized,
                    left: selectedCenter - _pipWidth / 2,
                    top: _barHeight - _pipBottom - _pipHeight,
                    width: _pipWidth,
                    height: _pipHeight,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: palette.link,
                        borderRadius: BorderRadius.circular(_pipHeight),
                        boxShadow: [
                          BoxShadow(
                            color: palette.link.withValues(
                              alpha: palette.isLight ? 0.28 : 0.45,
                            ),
                            blurRadius: 10,
                            spreadRadius: 0.5,
                          ),
                        ],
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      for (var i = 0; i < destinations.length; i++)
                        Expanded(
                          child: _NavTab(
                            destination: destinations[i],
                            selected: i == selectedIndex,
                            showBadge: badges.contains(i),
                            onTap: () => onDestinationSelected(i),
                          ),
                        ),
                      Expanded(
                        child: _ProfileTab(
                          avatar: avatar,
                          label: profileLabel,
                          color: profileColor,
                          selected: selectedIndex == destinations.length,
                          onTap: onProfileTap,
                        ),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ProfileTab extends StatefulWidget {
  const _ProfileTab({
    required this.avatar,
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final Widget avatar;
  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<_ProfileTab> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: widget.selected,
      label: 'Profile, ${widget.label}',
      // The avatar and username already carry their own text semantics.
      excludeSemantics: true,
      // TalkBack activates through the semantics action, not the gesture.
      onTap: () {
        AppHaptics.tap();
        widget.onTap();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) {
          AppHaptics.tap();
          _setPressed(true);
        },
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _pressed ? 0.9 : (widget.selected ? 1.03 : 1),
          duration: _pressed ? AppMotion.instant : AppMotion.fast,
          curve: AppMotion.emphasized,
          child: Padding(
            // The extra bottom space keeps the labels clear of the pip.
            padding: const EdgeInsets.only(left: 4, right: 4, bottom: 6),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 30,
                  height: 30,
                  child: Center(child: widget.avatar),
                ),
                const SizedBox(height: 2),
                AnimatedDefaultTextStyle(
                  duration: AppMotion.fast,
                  curve: AppMotion.emphasized,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.1,
                    fontWeight:
                        widget.selected ? FontWeight.w600 : FontWeight.w500,
                    letterSpacing: 0.1,
                    color: widget.color,
                  ),
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NavTab extends StatefulWidget {
  const _NavTab({
    required this.destination,
    required this.selected,
    required this.showBadge,
    required this.onTap,
  });

  final AppNavDestination destination;
  final bool selected;
  final bool showBadge;
  final VoidCallback onTap;

  @override
  State<_NavTab> createState() => _NavTabState();
}

class _NavTabState extends State<_NavTab> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    final activeColor = palette.link;
    final idleColor = palette.textSecondary.withValues(alpha: 0.92);
    final color = widget.selected ? activeColor : idleColor;

    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.destination.label,
      // The visible Text label and icon must not be announced twice.
      excludeSemantics: true,
      // TalkBack activates through the semantics action, not the gesture.
      onTap: () {
        AppHaptics.tap();
        widget.onTap();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) {
          AppHaptics.tap();
          _setPressed(true);
        },
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _pressed ? 0.94 : 1,
          duration: _pressed ? AppMotion.instant : AppMotion.fast,
          curve: AppMotion.emphasized,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 34,
                  height: 30,
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      AnimatedScale(
                        scale: widget.selected ? 1.05 : 1,
                        duration: AppMotion.fast,
                        curve: AppMotion.emphasized,
                        child: FaIcon(
                          widget.destination.icon,
                          size: 19,
                          color: color,
                        ),
                      ),
                      Positioned(
                        top: -1,
                        right: 1,
                        child: AnimatedScale(
                          key: ValueKey('nav-dot-${widget.destination.label}'),
                          scale: widget.showBadge ? 1 : 0,
                          duration: AppMotion.fast,
                          curve: AppMotion.spring,
                          child: Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: palette.error,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: palette.background,
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
                AnimatedDefaultTextStyle(
                  duration: AppMotion.fast,
                  curve: AppMotion.emphasized,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.1,
                    fontWeight:
                        widget.selected ? FontWeight.w600 : FontWeight.w500,
                    letterSpacing: 0.1,
                    color: color,
                  ),
                  child: Text(
                    widget.destination.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
