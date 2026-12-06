import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/workspace.dart';

class InkEngine {
  static List<InkPoint> finish(
    List<InkPoint> raw, {
    bool smooth = true,
    bool dehook = true,
    int? smoothing,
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
    final strength = smoothing ?? (smooth ? 2 : 0);
    if (strength == 0) return points;
    final neighborWeight = const [.0, .06, .10, .17][strength.clamp(0, 3)];
    final centerWeight = 1 - 2 * neighborWeight;
    return [
      points.first,
      for (var i = 1; i < points.length - 1; i++)
        InkPoint(
          points[i].x * centerWeight + (points[i - 1].x + points[i + 1].x) * neighborWeight,
          points[i].y * centerWeight + (points[i - 1].y + points[i + 1].y) * neighborWeight,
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
              pressure: stroke.pressure,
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

  static PageObject? heldShape(InkStroke stroke) {
    final points = stroke.points.map((point) => point.offset).toList();
    if (points.length < 5) return null;
    final bounds = Rect.fromLTRB(
      points.map((p) => p.dx).reduce(math.min), points.map((p) => p.dy).reduce(math.min),
      points.map((p) => p.dx).reduce(math.max), points.map((p) => p.dy).reduce(math.max),
    );
    if (bounds.longestSide < 24) return null;
    final closed = (points.first - points.last).distance < math.max(6, bounds.longestSide * .13);
    final tolerance = math.max(2.4, bounds.longestSide * (closed ? .055 : .04));
    final simplified = _simplify(points, tolerance);
    if (!closed) {
      final length = (points.last - points.first).distance;
      if (length < bounds.longestSide * .76) return null;
      if (simplified.length == 2 && points.every((p) => _distanceToLine(p, points.first, points.last) < tolerance)) {
        final from = points.first;
        var to = points.last;
        if ((to.dy - from.dy).abs() < length * .082) to = Offset(to.dx, from.dy);
        if ((to.dx - from.dx).abs() < length * .082) to = Offset(from.dx, to.dy);
        return shapeFromVertices(stroke, 'line', [from, to]);
      }
      if (simplified.length == 4 &&
          (simplified[1] - simplified[0]).distance > 2 * (simplified[2] - simplified[1]).distance &&
          (simplified[3] - simplified[1]).distance < tolerance * 2) {
        return shapeFromVertices(stroke, 'arrow', simplified.take(2).toList());
      }
      return null;
    }
    if (bounds.shortestSide < 16) return null;
    final vertices = simplified.take(simplified.length - 1).toList();
    if (points.length >= 12 && vertices.length >= 6) {
      final distances = points.map((p) {
        final x = (p.dx - bounds.center.dx) / (bounds.width / 2);
        final y = (p.dy - bounds.center.dy) / (bounds.height / 2);
        return (math.sqrt(x * x + y * y) - 1).abs();
      });
      if (distances.reduce((a, b) => a + b) / points.length < .13) {
        return PageObject(kind: 'shape', annotation: true, shape: 'ellipse', x: bounds.left, y: bounds.top,
          width: bounds.width, height: bounds.height, lineWidth: stroke.width, color: stroke.color);
      }
    }
    if (vertices.length < 3 || (vertices.length > 6 && vertices.length != 10)) return null;
    final turns = [
      for (var i = 0; i < vertices.length; i++)
        _turn(vertices[i], vertices[(i + 1) % vertices.length], vertices[(i + 2) % vertices.length]),
    ];
    final convex = turns.every((turn) => turn > .3) || turns.every((turn) => turn < -.3);
    final star = vertices.length == 10 && List.generate(10, (i) => turns[i] * turns[(i + 1) % 10] < 0).every((value) => value);
    if (!convex && !star) return null;
    final shape = switch (vertices.length) {
      3 => 'triangle', 4 => 'rectangle', 6 => 'hexagon', 10 => 'star', _ => 'polygon',
    };
    return shapeFromVertices(stroke, shape, vertices);
  }

  static PageObject shapeFromVertices(InkStroke stroke, String shape, List<Offset> vertices) {
    final x = vertices.map((p) => p.dx).reduce(math.min), y = vertices.map((p) => p.dy).reduce(math.min);
    final width = math.max(1.0, vertices.map((p) => p.dx).reduce(math.max) - x);
    final height = math.max(1.0, vertices.map((p) => p.dy).reduce(math.max) - y);
    return PageObject(kind: 'shape', annotation: true, shape: shape, x: x, y: y, width: width, height: height,
      color: stroke.color, lineWidth: stroke.width,
      vertices: [for (final p in vertices) Offset((p.dx - x) / width, (p.dy - y) / height)]);
  }

  static double _turn(Offset a, Offset b, Offset c) {
    final v = b - a, w = c - b;
    return math.atan2(v.dx * w.dy - v.dy * w.dx, v.dx * w.dx + v.dy * w.dy);
  }

  static double _distanceToLine(Offset point, Offset start, Offset end) {
    final delta = end - start;
    if (delta == Offset.zero) return (point - start).distance;
    final v = point - start;
    final amount = ((v.dx * delta.dx + v.dy * delta.dy) / delta.distanceSquared).clamp(0.0, 1.0);
    return (point - (start + delta * amount)).distance;
  }

  static List<Offset> _simplify(List<Offset> points, double tolerance) {
    if (points.length <= 2) return points;
    final sampled = points.length > 512
      ? [for (var i = 0; i < 511; i++) points[i * (points.length - 1) ~/ 511], points.last]
      : points;
    final segments = [(0, sampled.length - 1)];
    final kept = <int>{0, sampled.length - 1};
    while (segments.isNotEmpty) {
      final (start, end) = segments.removeLast();
      var distance = tolerance, index = 0;
      for (var i = start + 1; i < end; i++) {
        final next = _distanceToLine(sampled[i], sampled[start], sampled[end]);
        if (next > distance) { distance = next; index = i; }
      }
      if (index == 0) continue;
      kept.add(index);
      segments.addAll([(start, index), (index, end)]);
    }
    return [for (final index in kept.toList()..sort()) sampled[index]];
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
