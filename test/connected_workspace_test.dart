import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:align_notes/main.dart';
import 'package:align_notes/models/workspace.dart';
import 'package:align_notes/services/workspace_controller.dart';
import 'package:align_notes/core/document_layout.dart';
import 'package:align_notes/core/document_text.dart';
import 'package:align_notes/features/document/page_surface.dart';
import 'package:align_notes/features/document/b_panel.dart';
import 'package:align_notes/features/document/document_view.dart';
import 'package:align_notes/features/mindmap/mindmap_view.dart';
import 'package:align_notes/widgets/metal.dart';

import 'ui_review_capture.dart';
import 'ui_tool_actions.dart';

Future<void> mountConnected(
  WidgetTester tester,
  WorkspaceController c, {
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(c.dispose);
  await tester.pumpWidget(RepaintBoundary(child: AlignApp(controller: c)));
  await tester.pumpAndSettle();
}

Finder inlineField(WorkspaceController c) => find.byWidgetPredicate(
  (w) => w is TextField && identical(w.controller, c.inlineText),
);
LaserPainter laserPainter(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((w) => w.painter)
    .whereType<LaserPainter>()
    .first;

void main() {
  testWidgets('text double drag zoom never activates the keyboard', (
    tester,
  ) async {
    final c = WorkspaceController(WorkspaceData());
    c.addDocument('글자 확대');
    c.setTool(InkTool.text);
    await mountConnected(tester, c);
    final at =
        tester.getRect(find.byType(PageSurface).first).topLeft +
        const Offset(120, 150);
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 75));
    final second = await tester.startGesture(at);
    await second.moveBy(const Offset(0, 65));
    await tester.pump();
    await second.up();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(c.inlineText, isNull);
    expect(find.byType(EditableText), findsNothing);
    expect(c.page!.objects, isEmpty);
    final matrix = (c.session['zoom'] as Map)[c.activeId] as List;
    expect(matrix.first, greaterThan(1));
  });

  testWidgets(
    'laser preserves separate strokes and fades the complete trajectory only after idle',
    (tester) async {
      final c = WorkspaceController(WorkspaceData());
      c.addDocument('궤적');
      c.state('laser', true);
      c.setting('inkInput', 'touch');
      await mountConnected(
        tester,
        c,
      ); // Workspace starts with laser safely off.
      c.state('laser', true);
      await tester.pump();
      final at =
          tester.getRect(find.byType(PageSurface).first).topLeft +
          const Offset(100, 180);
      final stroke = await tester.startGesture(at);
      await stroke.moveBy(const Offset(45, 10));
      await tester.pump(const Duration(seconds: 3));
      expect(laserPainter(tester).opacity, 1);
      await stroke.up();
      await tester.pump(const Duration(milliseconds: 900));
      final next = await tester.startGesture(at + const Offset(80, 50));
      await next.moveBy(const Offset(35, -10));
      await next.up();
      await tester.pump(const Duration(milliseconds: 1400));
      expect(laserPainter(tester).points, hasLength(2));
      expect(laserPainter(tester).opacity, 1);
      expect((c.session['scroll'] as Map?)?[c.activeId] ?? 0, 0);
      await captureReview(tester, 'connected-laser-trajectory');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 100));
      expect(laserPainter(tester).opacity, inExclusiveRange(0.0, 1.0));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(laserPainter(tester).points, isEmpty);
      expect(c.page!.strokes, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'two fingers pan while zooming and the trailing finger never draws',
    (tester) async {
      final c = WorkspaceController(WorkspaceData());
      final doc = c.addDocument('동시 확대와 이동');
      doc.pages.add(NotePage());
      c.setting('inkInput', 'touch');
      await mountConnected(tester, c);
      c.state('laser', true);
      await tester.pump();
      final at =
          tester.getRect(find.byType(PageSurface).first).topLeft +
          const Offset(130, 220);
      final a = await tester.startGesture(at, pointer: 1);
      final b = await tester.startGesture(at + const Offset(90, 0), pointer: 2);
      await a.moveBy(const Offset(-35, -35));
      await b.moveBy(const Offset(35, -55));
      await tester.pump();
      final viewer = tester.state<DocumentViewState>(
        find.byType(DocumentView).first,
      );
      final matrix = viewer.transform.value.clone();
      expect(matrix.getMaxScaleOnAxis(), greaterThan(1.5));
      expect(matrix.storage[13], lessThan(-40));
      await b.up();
      await a.moveBy(const Offset(30, 60));
      await tester.pump();
      expect(viewer.transform.value.storage, matrix.storage);
      await a.up();
      await tester.pumpAndSettle();
      expect(c.navigatingDocuments, isEmpty);
      expect(laserPainter(tester).points, isEmpty);
      expect(doc.pages.expand((p) => p.strokes), isEmpty);
      await captureReview(tester, 'connected-pinch-pan');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('memo is placed at a tap, edits in the note, resizes and folds', (
    tester,
  ) async {
    final c = WorkspaceController(WorkspaceData());
    c.addDocument('메모');
    await mountConnected(tester, c);
    await selectDocumentGroup(tester, 'insert');
    await tapDocumentTool(tester, 'memo');
    expect(c.page!.objects, isEmpty);
    final at =
        tester.getRect(find.byType(PageSurface).first).topLeft +
        const Offset(95, 180);
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(inlineField(c), findsOneWidget);
    expect(find.text('저장'), findsNothing);
    await tester.enterText(inlineField(c), '연구 메모\n직접 입력합니다');
    await captureReview(tester, 'connected-memo-edit');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final memo = c.page!.objects.single;
    expect(memo.kind, 'memo');
    expect(memo.text, contains('연구 메모'));
    expect(c.inlineText, isNull);
    final width = memo.width;
    await tester.drag(find.byTooltip('메모 크기 조절'), const Offset(25, 18));
    await tester.pumpAndSettle();
    expect(memo.width, greaterThan(width));
    await captureReview(tester, 'connected-memo-resize');
    await tester.tap(find.byTooltip('메모 접기'));
    await tester.pumpAndSettle();
    expect(memo.collapsed, isTrue);
    await captureReview(tester, 'connected-memo-folded');
    await tester.tap(find.byTooltip('메모 펼치기'));
    await tester.pumpAndSettle();
    expect(memo.collapsed, isFalse);
    expect(memo.width, greaterThan(width));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'folder map shares double drag zoom and drag release never opens the menu',
    (tester) async {
      final c = WorkspaceController(WorkspaceData());
      final folder = c.addFolder('🔬 연구');
      folder.emoji = '🔬';
      c.state('documents', false);
      await mountConnected(tester, c, size: const Size(800, 1000));
      final map = tester.state<MindmapViewState>(find.byType(MindmapView));
      map.fitAll();
      await tester.pumpAndSettle();
      final previous = map.transform.value.getMaxScaleOnAxis(),
          blank = const Offset(80, 200);
      await tester.tapAt(blank);
      await tester.pump(const Duration(milliseconds: 75));
      final zoom = await tester.startGesture(blank);
      await zoom.moveBy(const Offset(0, 65));
      await zoom.up();
      await tester.pumpAndSettle();
      expect(map.transform.value.getMaxScaleOnAxis(), greaterThan(previous));
      final node = find.descendant(
        of: find.byType(MindmapView),
        matching: find.text('🔬 연구'),
      );
      await tester.ensureVisible(node);
      final origin = tester.getCenter(node);
      final drag = await tester.startGesture(origin);
      await tester.pump(const Duration(milliseconds: 650));
      await drag.moveBy(const Offset(25, 5));
      await drag.moveBy(const Offset(-25, -5));
      await drag.up();
      await tester.pumpAndSettle();
      expect(find.text('수정'), findsNothing);
      expect(find.text('삭제'), findsNothing);
      final hold = await tester.startGesture(tester.getCenter(node));
      await tester.pump(const Duration(milliseconds: 650));
      await hold.moveBy(const Offset(3, 1));
      await hold.up();
      await tester.pumpAndSettle();
      expect(find.text('수정'), findsOneWidget);
      expect(find.text('삭제'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'body reflow preserves rich text, legacy objects and page identities',
    (tester) async {
      final c = WorkspaceController(WorkspaceData());
      addTearDown(c.dispose);
      final doc = c.addDocument('본문');
      final page = doc.pages.single
        ..width = 280
        ..height = 330
        ..columns = 2
        ..margin = 18
        ..columnGap = 16;
      final legacy = PageObject(text: '기존 위치 글자', x: 130, y: 10);
      page.objects.add(legacy);
      final source = PageObject(
        body: true,
        groupId: 'body-flow',
        fontSize: 14,
        text: List.filled(150, '한글과 emoji 🧪 본문이 이어집니다.\n').join(),
        textRuns: [
          DocumentTextRun(0, 8, {'textSize': 20.0, 'textBold': true}),
        ],
      );
      final originalPageId = page.id;
      c.checkpoint();
      reflowBody(doc, page, source);
      c.changed();
      final pieces = [
        for (final p in doc.pages) ...p.objects.where((o) => o.body),
      ];
      expect(doc.pages.length, greaterThan(2));
      expect(pieces.map((o) => o.text).join(), source.text);
      expect(identical(page.objects.first, legacy), isTrue);
      expect(doc.pages.first.id, originalPageId);
      for (final p in doc.pages) {
        for (final o in p.objects.where((o) => o.body)) {
          expect(
            textColumns(p).any(
              (r) =>
                  (r.left - o.x).abs() < .01 && (r.width - o.width).abs() < .01,
            ),
            isTrue,
          );
          final layout = TextPainter(
            text: documentTextSpan(o.text, o.textRuns, documentTextStyle(o)),
            textDirection: TextDirection.ltr,
          )..layout(maxWidth: o.width);
          expect(layout.height, lessThanOrEqualTo(o.height + .01));
          layout.dispose();
        }
      }
      final joined = joinedBody(doc, pieces.first);
      expect(joined.text, source.text);
      expect(joined.textRuns.first.style['textBold'], true);
      final decoded = NoteDocument.fromJson(doc.toJson());
      expect(decoded.pages.first.columns, 2);
      expect(
        decoded.pages
            .expand((p) => p.objects)
            .where((o) => o.body)
            .map((o) => o.text)
            .join(),
        source.text,
      );
      c.undo();
      expect(c.active!.pages, hasLength(1));
      expect(c.active!.pages.first.id, originalPageId);
      expect(c.active!.pages.first.objects.single.text, '기존 위치 글자');
    },
  );

  testWidgets(
    'selection overrides survive page defaults and reset to inherit',
    (tester) async {
      final c = WorkspaceController(WorkspaceData());
      addTearDown(c.dispose);
      final doc = c.addDocument('서식');
      doc.pages.add(NotePage());
      final object = PageObject(
        body: true,
        groupId: 'body',
        text: '한글 크기 변경',
        textRuns: [
          DocumentTextRun(0, 2, {'textSize': 28.0}),
        ],
      );
      doc.pages.first.objects.add(object);
      c.textSetting('textSize', 20.0);
      final changed = c.page!.objects.single;
      expect(changed.fontSize, 20);
      expect(changed.textRuns.first.style['textSize'], 28.0);
      expect(doc.pages.last.textDefaults['textSize'], 18.0);
      final editor = DocumentTextController()..load(changed);
      addTearDown(editor.dispose);
      editor.selection = const TextSelection(baseOffset: 0, extentOffset: 4);
      expect(editor.isMixed('textSize'), true);
      editor.selection = const TextSelection(baseOffset: 0, extentOffset: 2);
      editor.resetSelectedStyle();
      expect(editor.styleValue('textSize'), 20);
      editor.apply('textBold', true);
      editor.selection = const TextSelection.collapsed(offset: 2);
      editor.value = const TextEditingValue(
        text: '한글! 크기 변경',
        selection: TextSelection.collapsed(offset: 3),
      );
      expect(
        editor.runs.any(
          (r) => r.start <= 2 && r.end >= 3 && r.style['textBold'] == true,
        ),
        true,
      );
    },
  );

  testWidgets(
    'long body input continues into columns and pages without closing the keyboard',
    (tester) async {
      final c = WorkspaceController(WorkspaceData());
      final doc = c.addDocument('단과 페이지');
      final first = doc.pages.single
        ..width = 280
        ..height = 330
        ..columns = 2
        ..margin = 18;
      c.setTool(InkTool.text);
      await mountConnected(tester, c);
      final at =
          tester.getRect(find.byType(PageSurface).first).topLeft +
          const Offset(40, 70);
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      final text = List.filled(60, '한글 본문과 🧪 이모지를 이어 씁니다.\n').join();
      await tester.enterText(inlineField(c), text);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(doc.pages.length, greaterThan(1));
      expect(c.page!.id, isNot(first.id));
      expect(inlineField(c), findsOneWidget);
      expect(
        doc.pages
            .expand((p) => p.objects)
            .where((o) => o.body)
            .map((o) => o.text)
            .join(),
        text,
      );
      await tester.enterText(inlineField(c), '${c.inlineText!.text}끝');
      c.commitInlineText!();
      await tester.pumpAndSettle();
      expect(
        doc.pages
            .expand((p) => p.objects)
            .where((o) => o.body)
            .map((o) => o.text)
            .join(),
        '${text}끝',
      );
      await captureReview(tester, 'connected-body-columns');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'folder browser always opens at root and keeps the map location',
    (tester) async {
      final c = WorkspaceController(WorkspaceData());
      final root = c.addFolder('연구실', emoji: '🔬');
      final leaf = c.addFolder('자료', parent: root.id);
      c.focusFolder(leaf.id);
      await mountConnected(tester, c);
      await tester.tap(find.text('폴더'));
      await tester.pumpAndSettle();
      final browser = find.byType(BPanel);
      final rootItem = find.descendant(of: browser, matching: find.text('연구실'));
      expect(rootItem, findsOneWidget);
      expect(c.folderId, leaf.id);
      await captureReview(tester, 'connected-folder-root');
      await tester.tap(rootItem);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: browser, matching: find.text('자료')),
        findsOneWidget,
      );
      expect(c.folderId, leaf.id);
      await tester.tap(find.byTooltip('닫기'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('폴더'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byType(BPanel), matching: find.text('연구실')),
        findsOneWidget,
      );
      expect(c.folderId, leaf.id);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('line holds override the default 45 degree rule for that line', (
    tester,
  ) async {
    final c = WorkspaceController(
      WorkspaceData(settings: {'inkInput': 'touch'}),
    );
    c.addDocument('직선');
    c.setTool(InkTool.shape);
    c.setting('shape', 'line');
    await mountConnected(tester, c);
    final at =
        tester.getRect(find.byType(PageSurface).first).topLeft +
        const Offset(100, 130);
    final snap = await tester.startGesture(at);
    await snap.moveBy(const Offset(80, 17));
    await snap.up();
    await tester.pumpAndSettle();
    final snapped = c.page!.objects.single;
    expect(snapped.freeAngle, false);
    expect(snapped.height, lessThan(2));
    final free = await tester.startGesture(at + const Offset(0, 70));
    await free.moveBy(const Offset(80, 17));
    await tester.pump(const Duration(milliseconds: 700));
    await free.up();
    await tester.pumpAndSettle();
    final arbitrary = c.page!.objects.last;
    expect(arbitrary.freeAngle, true);
    expect(arbitrary.height, greaterThan(10));
    expect(PageObject.fromJson(arbitrary.toJson()).freeAngle, true);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'pulling beyond the last page uses one add area and creates one page',
    (tester) async {
      final c = WorkspaceController(WorkspaceData());
      final doc = c.addDocument('페이지 추가');
      c.setTool(InkTool.hand);
      await mountConnected(tester, c);
      final viewport = tester.getRect(
        find.byKey(const ValueKey('document-viewport')),
      );
      final pull = await tester.startGesture(viewport.center);
      await pull.moveBy(const Offset(0, -150));
      await tester.pump();
      expect(find.text('새 페이지'), findsOneWidget);
      expect(doc.pages, hasLength(1));
      await captureReview(tester, 'connected-add-page');
      await pull.up();
      await tester.pumpAndSettle();
      expect(doc.pages, hasLength(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('portrait presentation keeps the script below the slide', (
    tester,
  ) async {
    final c = WorkspaceController(WorkspaceData());
    c.addDocument('세로 발표');
    c.page!.script = '대본은 아래에서 읽습니다.';
    c.state('presentScript', true);
    await mountConnected(tester, c);
    await selectDocumentGroup(tester, 'view');
    await tapDocumentTool(tester, 'presentation');
    await tester.tap(find.text('도구 설정'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('발표 시작'));
    await tester.pumpAndSettle();
    final script = find
        .ancestor(
          of: find.byType(SelectableText),
          matching: find.byType(Material),
        )
        .first;
    expect(
      tester.getRect(find.byType(PageSurface)).bottom,
      lessThanOrEqualTo(tester.getRect(script).top),
    );
    expect(
      tester.getRect(find.byTooltip('이전')).overlaps(tester.getRect(script)),
      false,
    );
    expect(
      tester.getRect(find.byTooltip('다음')).overlaps(tester.getRect(script)),
      false,
    );
    await captureReview(tester, 'connected-presentation-portrait');
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(800, 1100), const Size(1100, 800)]) {
    testWidgets(
      'optional tablet side tools preserve folder and document controls at $size',
      (tester) async {
        final c = WorkspaceController(
          WorkspaceData(settings: {'portraitSideTools': true}),
        );
        c.addFolder('연구실');
        final doc = c.addDocument('노트');
        c.state('documents', false);
        await mountConnected(tester, c, size: size);
        expect(find.byTooltip('새 폴더'), findsOneWidget);
        expect(tester.takeException(), isNull);
        c.openDocument(doc.id);
        await tester.pumpAndSettle();
        await tester.tap(documentTool('ink'));
        await tester.pumpAndSettle();
        await tester.tap(documentTool('pen'));
        await tester.pumpAndSettle();
        expect(find.text('즐겨찾기'), findsOneWidget);
        await captureReview(tester, 'connected-side-${size.width.toInt()}');
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final size in [
    const Size(360, 800),
    const Size(844, 390),
    const Size(800, 1100),
    const Size(1100, 800),
  ]) {
    testWidgets('connected dock keeps two rows at $size', (tester) async {
      final c = WorkspaceController(WorkspaceData(settings: {'dark': true}));
      c.addDocument('긴 문서 이름을 줄여 표시하는 연구 노트');
      await mountConnected(tester, c, size: size);
      await selectDocumentGroup(tester, 'ink');
      await tapDocumentTool(tester, 'highlighter');
      expect(
        tester.getSize(find.byKey(const ValueKey('document-tool-dock'))).height,
        92,
      );
      final favorite = tester.getRect(find.text('즐겨찾기')),
          settings = tester.getRect(find.text('도구 설정'));
      expect(favorite.left, lessThan(settings.left));
      expect(find.byType(AlignLogo), findsOneWidget);
      await captureReview(
        tester,
        'connected-dock-${size.width.toInt()}-${size.height.toInt()}',
      );
      expect(tester.takeException(), isNull);
    });
  }
}
