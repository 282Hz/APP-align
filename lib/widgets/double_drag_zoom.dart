import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// One convention across folder maps and documents: double touch, hold the
/// second touch, then drag down to zoom in or up to zoom out.
class DoubleDragZoom extends StatefulWidget {
  const DoubleDragZoom({
    super.key,
    required this.controller,
    required this.child,
    this.onEnd,
    this.minScale = .15,
    this.maxScale = 5,
  });
  final TransformationController controller;
  final Widget child;
  final VoidCallback? onEnd;
  final double minScale, maxScale;
  @override
  State<DoubleDragZoom> createState() => _DoubleDragZoomState();
}

class _DoubleDragZoomState extends State<DoubleDragZoom> {
  Offset? last, down;
  Duration? lastAt;
  bool moved = false;
  int? pointer;
  double? startScale;
  Offset? scene;
  DragZoomRecognizer? recognizer;
  @override
  Widget build(BuildContext context) => RawGestureDetector(
    gestures: {
      DragZoomRecognizer:
          GestureRecognizerFactoryWithHandlers<DragZoomRecognizer>(
            DragZoomRecognizer.new,
            (r) {
              recognizer = r;
              r.anchorFor = (e) =>
                  lastAt != null &&
                      e.timeStamp - lastAt! < kDoubleTapTimeout &&
                      (last! - e.localPosition).distance < 32
                  ? last
                  : null;
              r.onUpdate = (anchor, distance) {
                startScale ??= widget.controller.value.getMaxScaleOnAxis();
                scene ??= widget.controller.toScene(anchor);
                final scale = (startScale! * math.exp(distance / 165)).clamp(
                  widget.minScale,
                  widget.maxScale,
                );
                widget.controller.value = Matrix4.identity()
                  ..translateByDouble(
                    anchor.dx - scene!.dx * scale,
                    anchor.dy - scene!.dy * scale,
                    0,
                    1,
                  )
                  ..scaleByDouble(scale, scale, 1, 1);
              };
              r.onEnd = () {
                startScale = null;
                scene = null;
                last = null;
                lastAt = null;
                widget.onEnd?.call();
              };
            },
          ),
    },
    child: Listener(
      onPointerDown: (e) {
        if (e.kind != PointerDeviceKind.touch) return;
        if (pointer != null) {
          moved = true;
          last = null;
          lastAt = null;
          return;
        }
        pointer = e.pointer;
        down = e.localPosition;
        moved = false;
      },
      onPointerMove: (e) {
        if (pointer == e.pointer && (e.localPosition - down!).distance > 5)
          moved = true;
        recognizer?.consider(e);
      },
      onPointerUp: (e) {
        if (e.pointer != pointer) return;
        if (!moved) {
          last = down;
          lastAt = e.timeStamp;
        } else {
          last = null;
          lastAt = null;
        }
        pointer = null;
      },
      onPointerCancel: (e) {
        pointer = null;
        last = null;
        lastAt = null;
      },
      child: widget.child,
    ),
  );
}

class DragZoomRecognizer extends OneSequenceGestureRecognizer {
  DragZoomRecognizer() : super(supportedDevices: {PointerDeviceKind.touch});
  Offset? Function(PointerDownEvent)? anchorFor;
  void Function(Offset, double)? onUpdate;
  VoidCallback? onEnd;
  int? pointer;
  Offset? anchor;
  Offset down = Offset.zero;
  bool dragging = false;
  @override
  void addAllowedPointer(PointerDownEvent e) {
    if (pointer != null) {
      if (!dragging) resolve(GestureDisposition.rejected);
      return;
    }
    anchor = anchorFor?.call(e);
    if (anchor == null) return;
    pointer = e.pointer;
    down = e.localPosition;
    startTrackingPointer(e.pointer, e.transform);
  }

  void consider(PointerMoveEvent e) {
    if (e.pointer != pointer) return;
    final delta = e.localPosition - down;
    if (!dragging && delta.distance > 5) {
      if (delta.dy.abs() < delta.dx.abs()) {
        resolve(GestureDisposition.rejected);
        return;
      }
      dragging = true;
      resolve(GestureDisposition.accepted);
    }
    if (dragging) onUpdate?.call(anchor!, delta.dy);
  }

  @override
  void handleEvent(PointerEvent e) {
    if (e.pointer != pointer) return;
    if (e is PointerUpEvent || e is PointerCancelEvent) {
      if (dragging) {
        onEnd?.call();
        _finish(e.pointer);
      } else {
        resolve(GestureDisposition.rejected);
      }
    }
  }

  void _finish(int p) {
    stopTrackingPointer(p);
    pointer = null;
    dragging = false;
  }

  @override
  void rejectGesture(int p) {
    if (p == pointer) _finish(p);
    super.rejectGesture(p);
  }

  @override
  void didStopTrackingLastPointer(int p) {}
  @override
  String get debugDescription => 'double drag zoom';
}
