import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Reports a card once it has stayed at least half visible for ~900ms.
/// Kept local instead of adding `visibility_detector` as a dependency; the
/// feed's own Scrollable is the only ancestor we need.
class FeedImpressionDetector extends StatefulWidget {
  const FeedImpressionDetector({
    super.key,
    required this.postId,
    required this.position,
    required this.onImpression,
    required this.child,
  });

  final int postId;
  final int position;
  final void Function(int postId, int position, int visibleMs) onImpression;
  final Widget child;

  @override
  State<FeedImpressionDetector> createState() => _FeedImpressionDetectorState();
}

class _FeedImpressionDetectorState extends State<FeedImpressionDetector> {
  ScrollPosition? _scrollPosition;
  Timer? _timer;
  bool _reported = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _attach();
      _checkVisibility();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attach();
  }

  @override
  void didUpdateWidget(covariant FeedImpressionDetector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.postId != widget.postId) {
      _reported = false;
      _timer?.cancel();
      _timer = null;
    }
  }

  void _attach() {
    final position = Scrollable.maybeOf(context)?.position;
    if (identical(position, _scrollPosition)) return;
    _scrollPosition?.removeListener(_onScroll);
    _scrollPosition = position;
    _scrollPosition?.addListener(_onScroll);
  }

  void _onScroll() {
    if (!mounted || _reported) return;
    _checkVisibility();
  }

  void _checkVisibility() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;

    final top = box.localToGlobal(Offset.zero).dy;
    final bottom = top + box.size.height;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final visible = math.min(bottom, screenHeight) - math.max(top, 0.0);
    final threshold = math.min(120.0, box.size.height * 0.5);

    if (visible >= threshold) {
      _timer ??= Timer(const Duration(milliseconds: 900), _report);
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  void _report() {
    _timer = null;
    if (!mounted || _reported) return;
    _reported = true;
    widget.onImpression(widget.postId, widget.position, 1000);
  }

  @override
  void dispose() {
    _scrollPosition?.removeListener(_onScroll);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
