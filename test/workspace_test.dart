import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:align_notes/main.dart';
import 'package:align_notes/features/document/document_view.dart';
import 'package:align_notes/features/workspace/reference_window.dart';
import 'package:align_notes/models/workspace.dart';
import 'package:align_notes/services/workspace_controller.dart';

import 'ui_review_capture.dart';

WorkspaceController fixture({
  bool documents = false,
  bool left = false,
  bool dark = false,
}) {
  final c = WorkspaceController(
    WorkspaceData(settings: {'leftHand': left, 'dark': dark}),
  );
  final folder = c.addFolder('반도체 공정');
  folder.x = 520;
  folder.y = 400;
  c.focusFolder(folder.id);
  c.addFolder('논문', parent: folder.id)
    ..x = 770
    ..y = 260;
  final doc = c.addDocument('Lecture 01.pdf');
  doc.pages.single.background = BackgroundKind.grid;
  doc.pages.single.objects.add(PageObject(text: 'Alignment', fontSize: 30));
  doc.pages.single.strokes.add(
    InkStroke(
      tool: InkTool.pen,
      color: 0xff29333d,
      width: 2,
      points: const [
        InkPoint(60, 180, .5, 0),
        InkPoint(180, 200, .8, 20),
        InkPoint(280, 170, .7, 40),
      ],
    ),
  );
  doc.pages.add(doc.pages.single.duplicate(content: false));
  c.state('documents', documents);
  return c;
}

Future<void> mount(
  WidgetTester tester,
  WorkspaceController c,
  Size size,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(RepaintBoundary(child: AlignApp(controller: c)));
  await tester.pumpAndSettle();
}

void main() {
  for (final size in [const Size(412, 915), const Size(1280, 800)])
    for (final dark in [false, true]) {
      testWidgets('home ${size.width} dark=$dark', (tester) async {
        final c = fixture(dark: dark);
        addTearDown(c.dispose);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await mount(tester, c, size);
        expect(tester.takeException(), isNull);
        await captureReview(tester, 'home-${size.width.toInt()}-$dark');
        c.state('freeExplore', true);
        await tester.pumpAndSettle();
        await captureReview(tester, 'map-${size.width.toInt()}-$dark');
      });
    }
  for (final left in [false, true])
    testWidgets('document and page management left=$left', (tester) async {
      final c = fixture(documents: true, left: left);
      addTearDown(c.dispose);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await mount(tester, c, const Size(1280, 800));
      expect(find.byTooltip('공유'), findsOneWidget);
      await captureReview(tester, 'document-$left');
      final manage = find.byTooltip('편집');
      await tester.ensureVisible(manage);
      await tester.tap(manage);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('페이지'));
      await tester.pumpAndSettle();
      expect(find.text('페이지 편집'), findsOneWidget);
      await captureReview(tester, 'pages-$left');
      expect(tester.takeException(), isNull);
      final before = c.active!.pages.length;
      c.addPage();
      await tester.pumpAndSettle();
      expect(c.active!.pages.length, before + 1);
      c.duplicatePages({c.page!.id});
      await tester.pumpAndSettle();
      expect(c.active!.pages.length, before + 2);
      c.undo();
      await tester.pumpAndSettle();
      expect(c.active!.pages.length, before + 1);
    });
  testWidgets('phone panels and toolbar fit', (tester) async {
    final c = fixture(documents: true);
    addTearDown(c.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await mount(tester, c, const Size(412, 915));
    expect(tester.takeException(), isNull);
    await captureReview(tester, 'phone-document');
    await tester.tap(find.byTooltip('메뉴'));
    await tester.pumpAndSettle();
    await captureReview(tester, 'phone-menu');
    expect(tester.takeException(), isNull);
  });
  testWidgets('dark left-handed document survives phone rotation', (
    tester,
  ) async {
    final c = fixture(documents: true, left: true, dark: true);
    addTearDown(c.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await mount(tester, c, const Size(412, 915));
    await captureReview(tester, 'phone-dark-left');
    final id = c.activeId;
    tester.view.physicalSize = const Size(915, 412);
    await tester.pumpAndSettle();
    await captureReview(tester, 'phone-dark-left-landscape');
    expect(c.activeId, id);
    expect(c.leftHand, isTrue);
    final count = c.active!.pages.length;
    c.addPage();
    await tester.pumpAndSettle();
    expect(c.active!.pages, hasLength(count + 1));
    c.undo();
    await tester.pumpAndSettle();
    expect(c.active!.pages, hasLength(count));
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'tab plus opens folders and reference stays in place across tabs',
    (tester) async {
      final c = fixture(documents: true, dark: true);
      final original = c.active!;
      final other = c.addDocument('Reference Sample');
      other.pages.add(other.pages.single.duplicate(content: false));
      c.openDocument(original.id);
      addTearDown(c.dispose);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await mount(tester, c, const Size(412, 915));
      await tester.tap(find.byTooltip('탭 추가'));
      await tester.pumpAndSettle();
      expect(c.inDocuments, isFalse);
      expect(original.pages, hasLength(2));
      await tester.tap(find.byTooltip('폴더'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('이동'));
      await tester.pumpAndSettle();
      await captureReview(tester, 'document-add-actions');
      await tester.tap(find.byTooltip('참고창'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Reference Sample'));
      await tester.pumpAndSettle();
      final title = find.byKey(const Key('reference-title'));
      final originalLocation = tester.getTopLeft(title);
      expect(find.byType(ReferenceWindow), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is DocumentView && widget.readOnly,
        ),
        findsOneWidget,
      );
      await captureReview(tester, 'reference-expanded');
      await tester.tap(find.byTooltip('참고창 최소화'));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(title), originalLocation);
      await tester.drag(title, const Offset(30, 24));
      await tester.pumpAndSettle();
      final movedLocation = tester.getTopLeft(title);
      expect(movedLocation, isNot(originalLocation));
      await tester.tap(find.text('Reference Sample').first);
      await tester.pumpAndSettle();
      expect(c.activeId, other.id);
      expect(tester.getTopLeft(title), movedLocation);
      await captureReview(tester, 'reference-minimized-tab');
      await tester.tap(find.byTooltip('참고창 복원'));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(title), movedLocation);
      await tester.tap(find.byTooltip('참고창 닫기'));
      await tester.pumpAndSettle();
      expect(find.byType(ReferenceWindow), findsNothing);
    },
  );

  testWidgets(
    'double-tap pen replaces the dock and restores it without shifting the page',
    (tester) async {
      final c = fixture(documents: true, dark: true);
      c.setTool(InkTool.hand);
      addTearDown(c.dispose);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await mount(tester, c, const Size(915, 412));
      await tester.tap(find.byTooltip('필기'));
      await tester.pumpAndSettle();
      final pen = find.byTooltip('펜');
      await tester.tap(pen);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.text('밑줄 자동 인식'), findsNothing);
      final document = find.byKey(const ValueKey('document-viewport'));
      final documentBounds = tester.getRect(document);
      await tester.tap(pen);
      await tester.pump(const Duration(milliseconds: 75));
      await tester.tap(pen);
      await tester.pumpAndSettle();
      expect(find.text('펜 설정'), findsOneWidget);
      final panel = find.byKey(const ValueKey('big-b'));
      expect(tester.getRect(document), documentBounds);
      expect(tester.getRect(panel).right, 915);
      expect(tester.getSize(panel).width, lessThan(915 / 2));
      await captureReview(tester, 'compact-pen-landscape-dark');
      await tester.tapAt(const Offset(180, 160));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(tester.getRect(document), documentBounds);
      c.setTool(InkTool.fountain);
      c.setting('color', 0xff782214);
      c.setting('width', 4.5);
      c.setTool(InkTool.highlighter);
      c.setting('width', 10.0);
      c.setTool(c.lastTool(InkTool.pen));
      await tester.pumpAndSettle();
      expect(c.tool, InkTool.fountain);
      expect(c.color, 0xff782214);
      expect(c.width, 4.5);
      await tester.tap(pen);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(c.tool, InkTool.fountain);
      expect(c.width, 4.5);
    },
  );

  testWidgets(
    'portrait grid applies to the chosen documents without moving the viewport',
    (tester) async {
      final c = fixture(documents: true);
      final first = c.activeId!;
      final second = c.addDocument('Second note').id;
      c.openDocument(first);
      addTearDown(c.dispose);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await mount(tester, c, const Size(375, 800));
      await tester.ensureVisible(find.byTooltip('보기'));
      await tester.tap(find.byTooltip('보기'));
      await tester.pumpAndSettle();
      final viewport = find.byKey(const ValueKey('document-viewport'));
      final bounds = tester.getRect(viewport);
      await tester.ensureVisible(find.byTooltip('그리드 표시'));
      await tester.tap(find.byTooltip('그리드 표시'));
      await tester.pumpAndSettle();
      final panel = find.byKey(const ValueKey('big-b'));
      expect(tester.getRect(panel).bottom, 800);
      expect(tester.getRect(viewport), bounds);
      await captureReview(tester, 'phone-grid-settings');
      await tester.tap(find.byKey(const ValueKey(GridPreset.linesNarrow)));
      await tester.pump();
      expect(c.settings['recentGrid'], GridPreset.linesNarrow.name);
      await tester.tap(find.text('현재 창에 설정'));
      await tester.pumpAndSettle();
      expect(c.gridFor(first), GridPreset.linesNarrow);
      expect(c.gridFor(second), isNull);
      expect(tester.getRect(viewport), bounds);
      await tester.tap(find.byTooltip('그리드 숨김'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('그리드 표시'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('모든 창에 설정'));
      await tester.pumpAndSettle();
      expect(c.gridFor(first), GridPreset.linesNarrow);
      expect(c.gridFor(second), GridPreset.linesNarrow);
      await captureReview(tester, 'phone-grid-applied');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('left-handed large B panel enters at the left edge', (
    tester,
  ) async {
    final c = fixture(documents: true, left: true, dark: true);
    addTearDown(c.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await mount(tester, c, const Size(915, 412));
    await tester.tap(find.byTooltip('필기'));
    await tester.pumpAndSettle();
    final highlighter = find.byTooltip('형광펜');
    await tester.tap(highlighter);
    await tester.pump(const Duration(milliseconds: 75));
    await tester.tap(highlighter);
    await tester.pumpAndSettle();
    final panel = find.byKey(const ValueKey('big-b'));
    expect(tester.getRect(panel).left, 0);
    expect(find.text('형광펜 설정'), findsOneWidget);
    await captureReview(tester, 'landscape-left-highlight');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(c.tool, InkTool.highlighter);
    expect(tester.takeException(), isNull);
  });

  testWidgets('folder creation and navigation are connected', (tester) async {
    final c = WorkspaceController(WorkspaceData());
    addTearDown(c.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await mount(tester, c, const Size(412, 915));
    await tester.tap(find.text('폴더 만들기'));
    await tester.pumpAndSettle();
    await captureReview(tester, 'folder-create');
    await tester.tap(find.byTooltip('이모지 선택'));
    await tester.pumpAndSettle();
    await captureReview(tester, 'folder-emoji');
    await tester.enterText(find.byType(TextField).last, '현미경');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('현미경 연구'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '연구');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(c.data.nodes.single.name, '연구');
    expect(c.data.nodes.single.emoji, '🔬');
  });

  testWidgets('portrait tool menu swipes independently and mode long-press changes handedness', (tester) async {
    final c = fixture(documents: true);
    addTearDown(c.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await mount(tester, c, const Size(390, 844));
    final mode = find.byTooltip('문서');
    expect(tester.getSize(mode), const Size.square(64));
    expect(find.byTooltip('펜'), findsNothing);
    await tester.tap(find.byTooltip('필기'));
    await tester.pumpAndSettle();
    await captureReview(tester, 'design-ink-tools');
    await tester.tap(find.byTooltip('펜'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    await captureReview(tester, 'design-pen-presets');
    final dock = find.byKey(const ValueKey('main-tools'));
    await tester.drag(dock, const Offset(-115, 0));
    await tester.pumpAndSettle();
    await captureReview(tester, 'design-dock-swiped');
    final view = find.byTooltip('보기');
    expect(tester.getCenter(view).dx, lessThan(tester.getTopLeft(mode).dx));
    await tester.longPress(mode);
    await tester.pumpAndSettle();
    expect(c.leftHand, isFalse);
    expect(tester.getRect(find.text('오른손잡이용')).bottom, lessThan(tester.getTopLeft(mode).dy));
    await captureReview(tester, 'design-handedness-menu');
    await tester.tap(find.text('왼손잡이용'));
    await tester.pumpAndSettle();
    expect(c.leftHand, isTrue);
    expect(tester.getTopLeft(mode).dx, 12);
    await tester.tap(mode);
    await tester.pumpAndSettle();
    expect(c.inDocuments, isFalse);
    expect(find.byTooltip('폴더'), findsOneWidget);
    await captureReview(tester, 'design-left-folders');
    expect(tester.takeException(), isNull);
  });


  testWidgets('tool settings, paper and export panels use the portrait workspace', (tester) async {
    final c = fixture(documents: true);
    addTearDown(c.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await mount(tester, c, const Size(390, 844));

    Future<void> tap(String tooltip) async {
      await tester.ensureVisible(find.byTooltip(tooltip));
      await tester.tap(find.byTooltip(tooltip));
      await tester.pumpAndSettle();
    }
    Future<void> openTool(String label, String capture) async {
      final tool = find.byTooltip(label);
      await tester.tap(tool);
      await tester.pump(const Duration(milliseconds: 75));
      await tester.tap(tool);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('big-b')), findsOneWidget);
      await captureReview(tester, capture);
    }

    await tap('필기');
    await openTool('펜', 'design-pen-settings');
    await tester.tap(find.text('필압에 따라'));
    await tester.pumpAndSettle();
    expect(c.settings['penPressure'], 2);
    await captureReview(tester, 'design-pressure-settings');
    await tap('닫기');
    await openTool('형광펜', 'design-highlight-settings');
    await tap('닫기');
    await openTool('레이저', 'design-laser-settings');
    await tap('닫기');
    await openTool('지우개', 'design-eraser-settings');
    await tap('닫기');
    await tap('삽입');
    await openTool('도형', 'design-shape-settings');
    await tap('닫기');
    await tap('이미지');
    await captureReview(tester, 'design-image-tools');
    await tap('편집');
    await tap('용지');
    await captureReview(tester, 'design-paper-settings');
    await tester.tap(find.text('A5'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('현재 페이지'));
    await tester.pumpAndSettle();
    expect(c.page!.width, closeTo(419.53, .01));
    await tap('공유');
    expect(find.text('파일 저장'), findsOneWidget);
    await captureReview(tester, 'design-export');
    await tap('닫기');
    await tap('메뉴');
    await tester.tap(find.text('설정'));
    await tester.pumpAndSettle();
    await captureReview(tester, 'design-settings');
    expect(tester.takeException(), isNull);
  });

}
