import 'dart:io';

import 'package:align_notes/core/equation_input.dart';
import 'package:align_notes/main.dart';
import 'package:align_notes/models/workspace.dart';
import 'package:align_notes/services/local_store.dart';
import 'package:align_notes/services/pdf_service.dart';
import 'package:align_notes/services/workspace_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';

import 'ui_review_capture.dart';
import 'ui_tool_actions.dart';

void main() {
  test('equation input accepts ChatGPT TeX and common Word linear forms', () {
    expect(equationTex(r'\[\frac{x_1}{y^2}\]'), r'\frac{x_1}{y^2}');
    expect(equationTex('(a+b)/c'), r'\frac{a + b}{c}');
    expect(equationTex(r'\sqrt((a+b)/c)'), r'\sqrt{\frac{a + b}{c}}');
    expect(equationTex('x² + H₂O'), 'x^{2} + H_{2} O');
    expect(
      equationTex(r'\matrix(a&b@c&d)'),
      r'\begin{matrix}a & b \\ c & d\end{matrix}',
    );
    expect(() => equationTex('(a+b'), throwsFormatException);
  });

  testWidgets('insert order, paste, templates, preview and cancel', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final folder = Directory.systemTemp.createTempSync('align-equation-test');
    addTearDown(() => folder.deleteSync(recursive: true));
    final controller = WorkspaceController(WorkspaceData());
    addTearDown(controller.dispose);
    controller.addDocument('수식 시험');
    controller.state('documents', true);
    final binding = TestDefaultBinaryMessengerBinding.instance;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? <String, dynamic>{'text': r'\[\frac{m}{V}\]'}
          : null,
    );
    addTearDown(
      () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      AlignApp(controller: controller, pdf: PdfService(LocalStore(folder))),
    );
    await tester.pumpAndSettle();
    await selectDocumentGroup(tester, 'insert');
    final shape = find.byTooltip('도형');
    final equation = find.byTooltip('수식');
    expect(tester.getCenter(shape).dx, lessThan(tester.getCenter(equation).dx));
    await tester.ensureVisible(equation);
    await tester.tap(equation);
    await tester.pumpAndSettle();
    expect(find.text('수식 삽입'), findsOneWidget);
    await tester.tap(find.byTooltip('수식 붙여넣기'));
    await tester.pumpAndSettle();
    expect(find.byType(Math), findsNWidgets(9));
    await captureReview(tester, 'equation-paste-light');
    final input = find.byType(TextField);
    expect(
      tester.widget<TextField>(input).controller!.text,
      r'\[\frac{m}{V}\]',
    );
    await tester.enterText(input, '');
    await tester.tap(find.byTooltip('분수'));
    await tester.pumpAndSettle();
    final edit = tester.widget<TextField>(input).controller!;
    expect(edit.selection.textInside(edit.text), equationPlaceholder);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '삽입'))
          .onPressed,
      isNull,
    );
    await captureReview(tester, 'equation-template-light');
    await tester.tap(find.byTooltip('닫기'));
    await tester.pumpAndSettle();
    expect(controller.page!.objects, isEmpty);

    await tester.tap(equation);
    await tester.pumpAndSettle();
    // Keep Windows from memory-mapping the temporary image during this
    // storage check. The editor preview is rendered and captured above.
    controller.state('hideInk', true);
    const source = r'\frac{m}{V}';
    await tester.enterText(find.byType(TextField), source);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '삽입'));
    final deadline = DateTime.now().add(const Duration(seconds: 8));
    while (controller.page!.objects.isEmpty &&
        DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 24));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 24)),
      );
    }
    await tester.pumpAndSettle();
    final saved = controller.page!.objects.single;
    expect(saved.kind, 'equation');
    expect(saved.text, source);
    expect(saved.hasRasterAppearance, isTrue);
    expect(
      File(LocalStore(folder).blobPath(saved.asset!)).lengthSync(),
      greaterThan(8),
    );
    final restored = NotePage.fromJson(controller.page!.toJson())
        .objects
        .single;
    expect(restored.text, source);
    expect(restored.asset, saved.asset);
    controller.undo();
    await tester.pumpAndSettle();
    expect(controller.page!.objects, isEmpty);
    controller.redo();
    await tester.pumpAndSettle();
    expect(controller.page!.objects.single.text, source);
    expect(tester.takeException(), isNull);
  });
}
