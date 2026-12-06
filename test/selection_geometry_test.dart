import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:align_notes/features/document/page_surface.dart';
import 'package:align_notes/models/workspace.dart';

void main() {
  test('shape selection follows curved and rotated geometry', () {
    final shape = PageObject(kind: 'shape', shape: 'ellipse', x: 0, y: 0,
      width: 100, height: 50, rotation: .25);
    final outline = InkPainter.objectSelectionPath(shape);
    Path area(Rect rect) => Path()..addRect(rect);
    expect(InkPainter.matchesSelection(area(const Rect.fromLTWH(0, 0, 12, 10)),
      outline, partial: true), isFalse);
    final middle = area(const Rect.fromLTWH(45, 20, 10, 10));
    expect(InkPainter.matchesSelection(middle, outline, partial: true), isTrue);
    expect(InkPainter.matchesSelection(middle, outline, partial: false), isFalse);
    expect(InkPainter.matchesSelection(area(const Rect.fromLTRB(-10, -10, 110, 60)),
      outline, partial: false), isTrue);
  });

  test('a lasso intersects the continuous ink between sampled points', () {
    final stroke = InkStroke(tool: InkTool.pen, width: 4, color: 0xff000000,
      points: const [InkPoint(0, 0, .5, 0), InkPoint(100, 0, .5, 40)]);
    final target = InkPainter.strokeSelectionPath(stroke);
    final lasso = Path()..addPolygon(const [
      Offset(48, 1), Offset(49, 7), Offset(58, 4), Offset(55, 1),
    ], true);
    expect(InkPainter.matchesSelection(lasso, target, partial: true), isTrue);
    expect(InkPainter.matchesSelection(lasso, target, partial: false), isFalse);
  });
}
