import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Finder documentTool(String id) => find.byKey(ValueKey('tool-$id'));

Future<void> selectDocumentGroup(WidgetTester tester, String id) async {
  await tester.tap(find.byKey(const ValueKey('open-document-tools')));
  await tester.pumpAndSettle();
  final tool = documentTool(id);
  await tester.ensureVisible(tool);
  await tester.tap(tool);
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('닫기'));
  await tester.pumpAndSettle();
}

Future<void> tapDocumentTool(WidgetTester tester, String id) async {
  final tool = documentTool(id);
  await tester.ensureVisible(tool);
  await tester.tap(tool);
  await tester.pumpAndSettle();
}
