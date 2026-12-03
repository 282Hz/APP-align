import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/workspace.dart';

class InkEngine {
  static List<InkPoint> finish(
    List<InkPoint> raw, {
    bool smooth = true,
    bool dehook = true,
  }) {
    if (raw.length < 4) return List.of(raw);
    final points = List<InkPoint>.of(raw);
    // Only very short, fast endpoint excursions qualify. Corners within the
    // stroke (including Korean characters) are never removed.
    if (dehook && points.length > 7) {
      final distances = [
        for (var i = 2; i < points.length - 2; i++)
          (points[i].offset - points[i - 1].offset).distance,
      ]..sort();
      final median = distances[distances.length ~/ 2];
      for (final start in [true, false]) {
        final a = start ? points.first : points.last,
            b = start ? points[1] : points[points.length - 2];
        final c = start ? points[2] : points[points.length - 3];
        final jump = (a.offset - b.offset).distance;
        final reversal =
            (a.offset - b.offset).dx * (b.offset - c.offset).dx +
            (a.offset - b.offset).dy * (b.offset - c.offset).dy;
        if (jump > math.max(median * 5, 5) &&
            jump < 18 &&
            (a.t - b.t).abs() < 12 &&
            reversal < 0) {
          if (start)
            points.removeAt(0);
          else
            points.removeLast();
        }
      }
    }
    if (!smooth) return points;
    return [
      points.first,
      for (var i = 1; i < points.length - 1; i++)
        InkPoint(
          points[i].x * .8 + (points[i - 1].x + points[i + 1].x) * .1,
          points[i].y * .8 + (points[i - 1].y + points[i + 1].y) * .1,
          points[i].p,
          points[i].t,
          points[i].tilt,
        ),
      points.last,
    ];
  }

  static List<InkStroke> erase(
    List<InkStroke> strokes,
    Offset at,
    double radius, {
    bool whole = false,
  }) {
    final output = <InkStroke>[];
    for (final stroke in strokes) {
      if (!stroke.bounds.inflate(radius).contains(at)) {
        output.add(stroke);
        continue;
      }
      final hit = stroke.points.any(
        (p) => (p.offset - at).distance <= radius + stroke.width / 2,
      );
      if (!hit) {
        output.add(stroke);
        continue;
      }
      if (whole) continue;
      var segment = <InkPoint>[];
      void commit() {
        if (segment.isNotEmpty)
          output.add(
            InkStroke(
              groupId: stroke.groupId,
                tool: stroke.tool,
              color: stroke.color,
              width: stroke.width,
              opacity: stroke.opacity,
              points: segment,
            ),
          );
        segment = [];
      }

      for (final p in stroke.points) {
        if ((p.offset - at).distance > radius + stroke.width / 2) {
          segment.add(p);
        } else {
          commit();
        }
      }
      commit();
    }
    return output;
  }

  static bool polygonContains(List<Offset> polygon, Offset p) {
    bool inside = false;
    for (int i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
      final a = polygon[i], b = polygon[j];
      if (((a.dy > p.dy) != (b.dy > p.dy)) &&
          (p.dx < (b.dx - a.dx) * (p.dy - a.dy) / (b.dy - a.dy) + a.dx))
        inside = !inside;
    }
    return inside;
  }

  static (Offset, List<Offset>) snap(
    Rect moving,
    List<Rect> others,
    Size page, {
    double threshold = 6,
  }) {
    var dx = 0.0, dy = 0.0;
    final lines = <Offset>[];
    final xs = [
      0.0,
      page.width / 2,
      page.width,
      ...others.expand((r) => [r.left, r.center.dx, r.right]),
    ];
    final ys = [
      0.0,
      page.height / 2,
      page.height,
      ...others.expand((r) => [r.top, r.center.dy, r.bottom]),
    ];
    final horizontal=List<Rect>.of(others)..sort((a,b)=>a.left.compareTo(b.left));
    final vertical=List<Rect>.of(others)..sort((a,b)=>a.top.compareTo(b.top));
    for(var i=1;i<horizontal.length;i++){
      final gap=horizontal[i].left-horizontal[i-1].right;
      if(gap>=0){xs.add(horizontal[i].right+gap);xs.add(horizontal[i-1].left-gap);}
    }
    for(var i=1;i<vertical.length;i++){
      final gap=vertical[i].top-vertical[i-1].bottom;
      if(gap>=0){ys.add(vertical[i].bottom+gap);ys.add(vertical[i-1].top-gap);}
    }
    double bestX = threshold, bestY = threshold;
    for (final x in xs) {
      for (final m in [moving.left, moving.center.dx, moving.right]) {
        if ((x - m).abs() < bestX) {
          bestX = (x - m).abs();
          dx = x - m;
        }
      }
    }
    for (final y in ys) {
      for (final m in [moving.top, moving.center.dy, moving.bottom]) {
        if ((y - m).abs() < bestY) {
          bestY = (y - m).abs();
          dy = y - m;
        }
      }
    }
    if (bestX < threshold) lines.add(Offset(moving.left + dx, -1));
    if (bestY < threshold) lines.add(Offset(-1, moving.top + dy));
    return (Offset(dx, dy), lines);
  }
}
