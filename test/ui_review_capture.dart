import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> captureReview(WidgetTester tester, String name) async {
  final output = Platform.environment['UI_REVIEW_DIR'];
  if (output == null) return;
  await tester.pump();
  final root = tester.binding.renderViews.first;
  // Capture the actual widget tree through the app's test boundary.
  final candidates = tester.allRenderObjects
      .whereType<RenderRepaintBoundary>()
      .where((r) => r.size == root.size);
  if (candidates.isEmpty) return;
  final image = await candidates.first.toImage(pixelRatio: 1);
  try {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) throw StateError('PNG capture failed');
    await Directory(output).create(recursive: true);
    await File('$output/$name.png').writeAsBytes(bytes.buffer.asUint8List());
  } finally {
    image.dispose();
  }
}
