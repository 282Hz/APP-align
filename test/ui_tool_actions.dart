import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Finder documentTool(String id) => find.byKey(ValueKey('tool-$id'));
Finder toolControl(String tool, String id) =>
    find.byKey(ValueKey('c-$tool-$id'));
Finder floatingControls(String tool) =>
    find.byKey(ValueKey('floating-controls-$tool'));
Finder toolAdjustment(String tool, String id) =>
    find.byKey(ValueKey('adjustment-$tool-$id'));

Future<void> tapDocumentTool(WidgetTester tester, String id) async {
  await tapToolControl(tester, documentTool(id));
}

Future<void> openDocumentToolOptions(WidgetTester tester, String id) async {
  await tapToolControl(tester, documentTool('$id-options'));
}

Future<void> tapToolControl(WidgetTester tester, Finder tool) async {
  await tester.ensureVisible(tool);
  await tester.pumpAndSettle();
  await tester.tap(tool);
  await tester.pumpAndSettle();
}

Future<void> activateTextTool(WidgetTester tester) async {
  await tapDocumentTool(tester, 'insert');
  await tapToolControl(tester, toolControl('insert', 'text'));
}

Future<void> openCharacterFormatting(WidgetTester tester) async {
  await tapDocumentTool(tester, 'format');
  await tapDocumentTool(tester, 'letters');
  await tapToolControl(tester, toolControl('letters', 'style'));
}
