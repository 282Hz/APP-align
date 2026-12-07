import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:align_notes/main.dart';
import 'package:align_notes/models/workspace.dart';
import 'package:align_notes/services/workspace_controller.dart';
import 'package:align_notes/services/local_store.dart';
import 'package:align_notes/services/pdf_service.dart';
import 'package:align_notes/features/document/page_surface.dart';

import 'ui_review_capture.dart';
import 'ui_tool_actions.dart';

class PendingTextPdf extends PdfService {
  final recognized = Completer<List<TextHit>>();
  PendingTextPdf() : super(LocalStore(Directory.systemTemp));
  @override
  Future<List<TextHit>> text(NotePage p) => recognized.future;
}

Future<void> setup(
  WidgetTester tester,
  WorkspaceController c, {
  PdfService? pdf,
}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(c.dispose);
  await tester.pumpWidget(
    RepaintBoundary(
      child: AlignApp(controller: c, pdf: pdf),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('double-touch down zooms in and up zooms out', (tester) async {
    final c = WorkspaceController(WorkspaceData());
    final doc = c.addDocument('Zoom gesture');
    await setup(tester, c);
    final origin = tester.getCenter(
      find.byKey(const ValueKey('document-viewport')),
    );
    Future<void> doubleDrag(double y) async {
      await tester.tapAt(origin);
      await tester.pump(const Duration(milliseconds: 75));
      final move = await tester.startGesture(origin);
      await move.moveBy(Offset(0, y));
      await move.up();
      await tester.pumpAndSettle();
    }

    double zoom() =>
        ((c.session['zoom'] as Map)[doc.id] as List).first as double;
    await doubleDrag(75);
    expect(zoom(), greaterThan(1));
    await tester.pump(const Duration(milliseconds: 350));
    await doubleDrag(-75);
    expect(zoom(), closeTo(1, .05));
    expect(doc.pages.single.strokes, isEmpty);
  });

  testWidgets('stylus movement and palm drag leave the document zoom fixed', (
    tester,
  ) async {
    final c = WorkspaceController(WorkspaceData());
    final doc = c.addDocument('Pen and palm');
    doc.pages.add(NotePage());
    await setup(tester, c);
    final origin = tester.getCenter(
      find.byKey(const ValueKey('document-viewport')),
    );
    final pen = await tester.startGesture(
      origin,
      pointer: 21,
      kind: PointerDeviceKind.stylus,
    );
    await tester.pump();
    await pen.moveBy(const Offset(30, 0));
    final palm = await tester.startGesture(
      origin + const Offset(80, 70),
      pointer: 22,
    );
    await palm.moveBy(const Offset(45, 60));
    await tester.pump();
    await palm.up();
    await pen.moveBy(const Offset(15, 6));
    await pen.up();
    await tester.pumpAndSettle();
    final matrix = (c.session['zoom'] as Map?)?[doc.id] as List?;
    expect(matrix?.first ?? 1.0, 1.0);
    expect((c.session['scroll'] as Map?)?[doc.id] ?? 0.0, 0.0);
    expect(doc.pages.first.strokes, hasLength(1));
  });

  testWidgets(
    'text recognition completion preserves the next active pen gesture',
    (tester) async {
      final c = WorkspaceController(WorkspaceData());
      c.addDocument('Recognition');
      c.state('bVisible', false);
      final pdf = PendingTextPdf();
      c.setTool(InkTool.highlighter);
      c.setting('highlightMode', 'text');
      await setup(tester, c, pdf: pdf);
      final at =
          tester.getRect(find.byType(PageSurface).first).topLeft +
          const Offset(180, 220);
      final first = await tester.startGesture(
        at,
        kind: PointerDeviceKind.stylus,
      );
      await first.moveBy(const Offset(40, 0));
      await first.up();
      c.setTool(InkTool.pen);
      final second = await tester.startGesture(
        at + const Offset(0, 60),
        kind: PointerDeviceKind.stylus,
      );
      await second.moveBy(const Offset(20, 5));
      pdf.recognized.complete([]);
      await tester.pump();
      await second.moveBy(const Offset(20, 5));
      await second.up();
      await tester.pumpAndSettle();
      expect(c.page!.strokes.map((s) => s.tool), [
        InkTool.highlighter,
        InkTool.pen,
      ]);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('a cancelled palm pointer does not discard a pen stroke', (
    tester,
  ) async {
    final c = WorkspaceController(WorkspaceData());
    c.addDocument('Palm rejection');
    c.state('bVisible', false);
    await setup(tester, c);
    final at =
        tester.getRect(find.byType(PageSurface).first).topLeft +
        const Offset(180, 220);
    final pen = await tester.startGesture(
      at,
      pointer: 11,
      kind: PointerDeviceKind.stylus,
    );
    await pen.moveBy(const Offset(25, 10));
    final palm = await tester.startGesture(
      at + const Offset(55, 55),
      pointer: 12,
      kind: PointerDeviceKind.touch,
    );
    await palm.cancel();
    await pen.moveBy(const Offset(30, -10));
    await pen.up();
    await tester.pumpAndSettle();
    expect(c.page!.strokes, hasLength(1));
    expect(c.page!.strokes.single.points.length, greaterThan(1));
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'stylus writes vector ink; touch scroll does not ink; lock rejects strokes',
    (tester) async {
      final c = WorkspaceController(WorkspaceData());
      c.addDocument('Stylus');
      c.state('bVisible', false);
      await setup(tester, c);
      final surface = find.byType(PageSurface).first,
          rect = tester.getRect(surface),
          at = rect.topLeft + const Offset(180, 220);
      final pen = await tester.startGesture(at, kind: PointerDeviceKind.stylus);
      await pen.moveBy(const Offset(40, 10));
      await pen.moveBy(const Offset(40, -10));
      await pen.up();
      await tester.pumpAndSettle();
      expect(c.page!.strokes.length, 1);
      expect(c.page!.strokes.single.points.length, greaterThan(1));
      final finger = await tester.startGesture(
        at,
        kind: PointerDeviceKind.touch,
      );
      await finger.moveBy(const Offset(0, -45));
      await finger.up();
      await tester.pumpAndSettle();
      expect(c.page!.strokes.length, 1);
      c.state('locked', true);
      final locked = await tester.startGesture(
        at,
        kind: PointerDeviceKind.stylus,
      );
      await locked.moveBy(const Offset(20, 20));
      await locked.up();
      await tester.pumpAndSettle();
      expect(c.page!.strokes.length, 1);
      await captureReview(tester, 'stylus-lock');
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'document tabs retain per-document state and drag creates a split',
    (tester) async {
      final c = WorkspaceController(WorkspaceData());
      final a = c.addDocument('Document A');
      final b = c.addDocument('Document B');
      c.state('bVisible', false);
      await setup(tester, c);
      await tester.tap(find.text('Document A'));
      await tester.pumpAndSettle();
      expect(c.activeId, a.id);
      await tester.longPress(find.text('Document B'));
      await tester.pumpAndSettle();
      // A sustained tab drag, rather than a separate split command.
      final origin = tester.getCenter(find.text('Document B'));
      final drag = await tester.startGesture(origin);
      await tester.pump(const Duration(milliseconds: 600));
      await drag.moveTo(const Offset(1000, 400));
      await drag.up();
      await tester.pumpAndSettle();
      expect(c.session['splitPair'], containsAll([a.id, b.id]));
      await captureReview(tester, 'two-documents');
      c.activate(b.id);
      await tester.pumpAndSettle();
      expect(find.byType(PageSurface), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'notes, animations and presentation controls render without covering script',
    (tester) async {
      final c = WorkspaceController(WorkspaceData());
      final d = c.addDocument('Presentation');
      c.state('bVisible', false);
      final o = PageObject(text: 'Presentation', fontSize: 36);
      d.pages.single.objects.add(o);
      d.pages.single.script = '발표 대본은 자료와 독립적으로 스크롤합니다.';
      d.pages.single.effects.add(
        PageEffect(objectId: o.id, kind: EffectKind.fade),
      );
      await setup(tester, c);
      await selectDocumentGroup(tester, 'view');
      await tester.tap(find.byTooltip('발표'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('도구 설정'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('발표 시작'));
      await tester.pumpAndSettle();
      await captureReview(tester, 'presentation');
      await tester.tap(find.byTooltip('대본'));
      await tester.pumpAndSettle();
      await captureReview(tester, 'presentation-notes');
      await tester.tapAt(const Offset(1100, 350));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('레이저'));
      await tester.pumpAndSettle();
      await captureReview(tester, 'presentation-laser');
      final scriptPane = find
          .ancestor(
            of: find.byType(SelectableText),
            matching: find.byType(Material),
          )
          .first;
      expect(
        tester
            .getRect(find.byTooltip('이전'))
            .overlaps(tester.getRect(scriptPane)),
        isFalse,
      );
      expect(
        tester
            .getRect(find.byTooltip('다음'))
            .overlaps(tester.getRect(scriptPane)),
        isFalse,
      );
      c.setting('leftHand', true);
      await tester.pumpAndSettle();
      await captureReview(tester, 'presentation-laser-left');
      expect(
        tester
            .getRect(find.byTooltip('이전'))
            .overlaps(tester.getRect(scriptPane)),
        isFalse,
      );
      expect(
        tester
            .getRect(find.byTooltip('다음'))
            .overlaps(tester.getRect(scriptPane)),
        isFalse,
      );
    },
  );
}
