import 'package:flutter/widgets.dart';

/// Horizontal scrolling within a small selection panel.
class PickerStripMotion {
  PickerStripMotion(TickerProvider vsync, {double initialOffset = 0})
    : scroll = ScrollController(initialScrollOffset: initialOffset),
      _glide = AnimationController.unbounded(vsync: vsync) {
    _glide.addListener(_moveWithInertia);
  }

  static const physics = NeverScrollableScrollPhysics();
  static const duration = Duration(milliseconds: 220);
  static const curve = Curves.easeOutCubic;

  ScrollController scroll;
  final AnimationController _glide;

  double _clampToViewport(double value) =>
      value.clamp(0.0, scroll.position.maxScrollExtent).toDouble();

  /// Scroll within the current page and return any unconsumed drag distance.
  double drag(double delta) {
    if (!scroll.hasClients) return delta;
    final before = scroll.offset;
    final after = _clampToViewport(before - delta);
    scroll.jumpTo(after);
    return delta + (after - before);
  }

  void stop() => _glide.stop();

  void _moveWithInertia() {
    if (!scroll.hasClients) return;
    final value = _clampToViewport(_glide.value);
    scroll.jumpTo(value);
    if (value != _glide.value) stop();
  }

  Future<void> coast(double velocity) async {
    if (!scroll.hasClients ||
        velocity.abs() <= 50 ||
        scroll.position.maxScrollExtent <= 0)
      return;
    try {
      await _glide
          .animateWith(
            ClampingScrollSimulation(
              position: scroll.offset,
              velocity: -velocity,
            ),
          )
          .orCancel;
    } on TickerCanceled {
      // A new gesture, a section change, or disposal stopped this scroll.
    }
  }

  Future<void> reveal(double offset, {bool animate = true}) async {
    if (!scroll.hasClients) return;
    stop();
    final target = _clampToViewport(offset);
    if (animate) {
      await scroll.animateTo(target, duration: duration, curve: curve);
    } else {
      scroll.jumpTo(target);
    }
  }

  void dispose() {
    _glide.dispose();
    scroll.dispose();
  }
}
