import 'package:align_notes/models/workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'ui_review_capture.dart';
import 'ui_tool_actions.dart';
import 'workspace_test.dart' show fixture, mount;

void main() {
  testWidgets(
    'TXT groups children horizontally and adjusts one control at a time',
    (tester) async {
      final c = fixture(documents: true);
      c.active!
        ..title = '강의노트.txt'
        ..metadata['originalFormat'] = 'txt';
      addTearDown(c.dispose);
      await mount(tester, c, const Size(360, 800));
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final listBefore = tester.getRect(documentTool('list'));
      await tapDocumentTool(tester, 'format');
      final parent = tester.getRect(documentTool('format'));
      for (final id in ['paragraph', 'letters', 'list']) {
        expect(tester.getRect(documentTool(id)).center.dy, parent.center.dy);
      }
      expect(
        tester.getRect(documentTool('paragraph')).left,
        greaterThan(parent.right),
      );
      expect(
        tester.getRect(documentTool('list')).left,
        greaterThan(listBefore.left),
      );
      expect(documentTool('pen'), findsNothing);
      await captureReview(tester, 'c-format-group-portrait');

      final page = find.byKey(const ValueKey('document-viewport'));
      final pageBounds = tester.getRect(page);
      final barrierCount = find.byType(ModalBarrier).evaluate().length;
      await tapDocumentTool(tester, 'letters');
      expect(floatingControls('letters'), findsOneWidget);
      expect(find.text('명조'), findsNothing);
      await tapToolControl(tester, toolControl('letters', 'font'));
      expect(toolAdjustment('letters', 'font'), findsOneWidget);
      expect(find.text('굵게'), findsNothing);
      await tapToolControl(tester, find.text('명조'));
      expect(c.page!.objects.single.fontFamily, 'serif');
      expect(tester.getRect(page), pageBounds);
      expect(find.byType(ModalBarrier), findsNWidgets(barrierCount));
      await captureReview(tester, 'c-font-portrait');
      await tapToolControl(tester, find.byTooltip('닫기'));
      expect(floatingControls('letters'), findsOneWidget);
      expect(toolAdjustment('letters', 'font'), findsNothing);
      await tapToolControl(tester, toolControl('letters', 'color'));
      await tapToolControl(tester, find.byTooltip('사용자 지정 색상'));
      expect(find.byType(ModalBarrier), findsNWidgets(barrierCount));
      expect(find.text('HEX'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'left-hand C row scrolls independently and keeps pen pressure selection',
    (tester) async {
      final c = fixture(documents: true, left: true, dark: true);
      c.active!.metadata['originalFormat'] = 'pdf';
      addTearDown(c.dispose);
      await mount(tester, c, const Size(360, 800));
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await openDocumentToolOptions(tester, 'pen');
      final controls = floatingControls('pen');
      final zoom = tester.getRect(documentTool('highlighter'));
      final row = find.descendant(
        of: controls,
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(row).position;
      expect(position.maxScrollExtent, greaterThan(0));
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(tester.getRect(documentTool('highlighter')), zoom);
      await tapToolControl(tester, toolControl('pen', 'pressure'));
      expect(find.text('볼펜'), findsNothing);
      await tapToolControl(tester, find.text('보통'));
      expect(c.settings['penPressure'], 2);
      tester.view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();
      final adjustment = toolAdjustment('pen', 'pressure');
      expect(
        tester.getRect(adjustment).bottom,
        lessThan(tester.getRect(controls).top),
      );
      await captureReview(tester, 'c-pressure-landscape-left-dark');
      await tapToolControl(tester, find.byTooltip('닫기'));
      expect(adjustment, findsNothing);
      expect(controls, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('shape rotation changes the selected shape and can be undone', (
    tester,
  ) async {
    final c = fixture(documents: true);
    final page = c.page!;
    final shape = PageObject(kind: 'shape', shape: 'rectangle');
    page.objects.add(shape);
    c.selectionFor(c.activeId!, page.id).add(shape.id);
    addTearDown(c.dispose);
    await mount(tester, c, const Size(844, 390));
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await openDocumentToolOptions(tester, 'shape');
    await tapToolControl(tester, toolControl('shape', 'rotation'));
    final adjustment = toolAdjustment('shape', 'rotation');
    final field = find.descendant(
      of: adjustment,
      matching: find.byType(TextFormField),
    );
    await tester.enterText(field, '90');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(shape.rotation, closeTo(1.5708, .001));
    await captureReview(tester, 'c-shape-rotation-landscape');
    c.undo();
    await tester.pumpAndSettle();
    expect(
      c.page!.objects.singleWhere((object) => object.id == shape.id).rotation,
      0,
    );
    expect(tester.takeException(), isNull);
  });
}
