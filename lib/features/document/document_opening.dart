import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Paints the live page from its file icon without changing its layout or zoom.
class DocumentOpening extends StatefulWidget {
  const DocumentOpening({super.key, this.origin, this.onComplete, required this.child});

  final Rect? origin;
  final VoidCallback? onComplete;
  final Widget child;

  @override
  State<DocumentOpening> createState() => _DocumentOpeningState();
}

class _DocumentOpeningState extends State<DocumentOpening>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion = AnimationController(
    vsync: this, duration: const Duration(milliseconds: 235), value: 1,
  )..addStatusListener((status) {
      if (status == AnimationStatus.completed) widget.onComplete?.call();
    });

  Rect? _from;
  Size? _size;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void didUpdateWidget(covariant DocumentOpening oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.origin != widget.origin) _prepare();
  }

  void _prepare() {
    final origin = widget.origin;
    if (origin == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.origin != origin) return;
      final box = context.findRenderObject();
      if (MediaQuery.disableAnimationsOf(context) ||
          box is! RenderBox || !box.hasSize || box.size.isEmpty || origin.isEmpty) {
        widget.onComplete?.call();
        return;
      }
      final center = box.globalToLocal(origin.center);
      final sx = (box.globalToLocal(origin.topRight) -
          box.globalToLocal(origin.topLeft)).distance;
      final sy = (box.globalToLocal(origin.bottomLeft) -
          box.globalToLocal(origin.topLeft)).distance;
      final start = math.min(sx / box.size.width, sy / box.size.height).clamp(.025, .85);
      _size = box.size;
      _from = Rect.fromCenter(center: center, width: box.size.width * start,
        height: box.size.height * start);
      _motion.forward(from: 0);
    });
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _motion,
    child: widget.child,
    builder: (context, child) {
      final from = _from;
      final size = _size;
      if (from == null || size == null || _motion.isCompleted) {
        return widget.origin != null && from == null ? Opacity(opacity: 0, child: child) : child!;
      }
      final dest = Offset.zero & size;
      final rect = Rect.lerp(from, dest, Curves.easeOutCubic.transform(_motion.value))!;
      return Transform(
        transform: Matrix4.identity()
          ..translateByDouble(rect.left, rect.top, 0, 1)
          ..scaleByDouble(rect.width / dest.width, rect.height / dest.height, 1, 1),
        transformHitTests: false,
        child: child,
      );
    },
  );
}
