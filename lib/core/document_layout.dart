import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/workspace.dart';
import '../core/ids.dart';
import 'document_text.dart';

List<Rect> textColumns(NotePage page) {
  final margin = page.margin.clamp(8.0, math.min(page.width, page.height) / 3);
  final count = page.columns.clamp(1, 8);
  final gap = math.min(
    page.columnGap,
    math.max(0, (page.width - margin * 2) / (count * 2)),
  );
  final width = (page.width - 2 * margin - gap * (count - 1)) / count;
  return [
    for (var i = 0; i < count; i++)
      Rect.fromLTWH(
        margin + i * (width + gap),
        margin,
        width,
        page.height - 2 * margin,
      ),
  ];
}

/// Runs remain UTF-16 ranges throughout layout and export. Old positioned text
/// is never converted implicitly. Reflow only touches this logical body group.
List<DocumentTextRun> sliceTextRuns(
  List<DocumentTextRun> runs,
  int start,
  int end,
) => [
  for (final run in runs)
    if (run.end > start && run.start < end)
      DocumentTextRun(
        math.max(run.start, start) - start,
        math.min(run.end, end) - start,
        Map.of(run.style),
      ),
];

PageObject joinedBody(NoteDocument document, PageObject selected) {
  final pieces = [
    for (final page in document.pages)
      ...page.objects.where((o) => o.body && o.groupId == selected.groupId),
  ];
  final result = PageObject.fromJson(selected.toJson())
    ..text = ''
    ..textRuns = [];
  for (final piece in pieces) {
    final offset = result.text.length;
    result.textRuns.addAll([
      for (final run in piece.textRuns)
        DocumentTextRun(
          run.start + offset,
          run.end + offset,
          Map.of(run.style),
        ),
    ]);
    result.text += piece.text;
  }
  return result;
}

void reflowBody(NoteDocument document, NotePage origin, PageObject source) {
  source.groupId ??= newId();
  var first = document.pages.indexWhere(
    (p) => p.objects.any((o) => o.body && o.groupId == source.groupId),
  );
  if (first < 0) first = document.pages.indexOf(origin);
  if (first < 0) return;
  final previous = <PageObject>[];
  for (final page in document.pages) {
    previous.addAll(
      page.objects.where((o) => o.body && o.groupId == source.groupId),
    );
    page.objects.removeWhere((o) => o.body && o.groupId == source.groupId);
  }
  var offset = 0, pageIndex = first, piece = 0;
  do {
    if (pageIndex >= document.pages.length) {
      document.pages.add(
        document.pages.last.duplicate(content: false)..objects.clear(),
      );
    }
    var page = document.pages[pageIndex];
    if (page.objects.any((o) => o.body && o.groupId != source.groupId)) {
      page = page.duplicate(content: false)..objects.clear();
      document.pages.insert(pageIndex, page);
    }
    for (final column in textColumns(page)) {
      if (offset >= source.text.length) break;
      final remaining = source.text.substring(offset);
      final prototype = PageObject.fromJson(source.toJson());
      applyObjectTextDefaults(prototype, page.textDefaults);
      final painter = TextPainter(
        textDirection: TextDirection.ltr,
        textAlign: documentTextAlign(source.align),
      );
      int fitted(int count) {
        painter.text = documentTextSpan(
          remaining.substring(0, count),
          sliceTextRuns(source.textRuns, offset, offset + count),
          documentTextStyle(prototype),
        );
        painter.layout(maxWidth: column.width);
        return painter.height <= column.height + .01 ? 1 : 0;
      }

      final boundaries = <int>[0];
      for (final grapheme in remaining.characters) {
        boundaries.add(boundaries.last + grapheme.length);
      }
      var low = 0, high = boundaries.length - 1;
      while (low < high) {
        final mid = (low + high + 1) ~/ 2;
        if (fitted(boundaries[mid]) == 1) {
          low = mid;
        } else {
          high = mid - 1;
        }
      }
      var count = boundaries[math.max(1, low)];
      if (count < remaining.length) {
        final breakAt = remaining.lastIndexOf(RegExp(r'[\s\n]'), count - 1);
        if (breakAt > count * .65 && boundaries.contains(breakAt + 1))
          count = breakAt + 1;
      }
      final object = PageObject.fromJson(prototype.toJson())
        ..id = piece < previous.length ? previous[piece].id : newId()
        ..body = true
        ..annotation = true
        ..x = column.left
        ..y = column.top
        ..width = column.width
        ..height = column.height
        ..text = source.text.substring(offset, offset + count)
        ..textRuns = sliceTextRuns(source.textRuns, offset, offset + count);
      page.objects.add(object);
      offset += count;
      piece++;
      painter.dispose();
    }
    pageIndex++;
  } while (offset < source.text.length);
}

class TextLayoutPainter extends CustomPainter {
  const TextLayoutPainter(this.page, {this.activeColumn = 0});
  final NotePage page;
  final int activeColumn;
  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / page.width;
    final columns = textColumns(page);
    for (final (index, column) in columns.indexed) {
      final rect = Rect.fromLTWH(
        column.left * scale,
        column.top * scale,
        column.width * scale,
        column.height * scale,
      );
      final path = Path()..addRect(rect);
      final paint = Paint()
        ..color = const Color(0xff718493)
            .withValues(alpha: index == activeColumn ? .42 : .23)
        ..style = PaintingStyle.stroke
        ..strokeWidth = .65;
      for (final metric in path.computeMetrics()) {
        for (var distance = 0.0; distance < metric.length; distance += 7) {
          canvas.drawPath(
            metric.extractPath(distance, math.min(distance + 3, metric.length)),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(TextLayoutPainter old) => true;
}

/// Replace a single editable column in its logical flow without changing the
/// text or explicit character styles in the other columns.
PageObject updatedBody(NoteDocument document, PageObject segment) {
  final pieces = [
    for (final page in document.pages)
      ...page.objects.where((o) => o.body && o.groupId == segment.groupId),
  ];
  if (pieces.isEmpty) return PageObject.fromJson(segment.toJson());
  final combined = PageObject.fromJson(pieces.first.toJson())
    ..text = ''
    ..textRuns = [];
  for (final old in pieces) {
    final part = old.id == segment.id ? segment : old;
    final offset = combined.text.length;
    combined.text += part.text;
    combined.textRuns.addAll([
      for (final run in part.textRuns)
        DocumentTextRun(
          run.start + offset,
          run.end + offset,
          Map.of(run.style),
        ),
    ]);
  }
  return combined;
}
