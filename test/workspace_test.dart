import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:align_notes/main.dart';
import 'package:align_notes/features/document/document_view.dart';
import 'package:align_notes/features/document/document_opening.dart';
import 'package:align_notes/features/mindmap/mindmap_view.dart';
import 'package:align_notes/features/workspace/reference_window.dart';
import 'package:align_notes/models/workspace.dart';
import 'package:align_notes/services/workspace_controller.dart';

import 'ui_review_capture.dart';
import 'ui_tool_actions.dart';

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
      await selectDocumentGroup(tester, 'edit');
      await tapDocumentTool(tester, 'pages');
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
    await tester.tap(find.byTooltip('설정'));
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
      await tester.tap(find.byTooltip('탭 추가').hitTestable());
      await tester.pumpAndSettle();
      expect(c.inDocuments, isFalse);
      expect(original.pages, hasLength(2));
      expect(find.byTooltip('폴더 홈'), findsOneWidget);
      expect(find.text('새 탭'), findsOneWidget);
      await tester.tap(find.byTooltip('새 탭 닫기'));
      await tester.pumpAndSettle();
      expect(c.activeId, original.id);
      expect(c.inDocuments, isTrue);
      await tester.tap(find.byTooltip('이동'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('참고창'), findsNothing);
      await captureReview(tester, 'document-add-actions');
      final origin = tester.getCenter(
        find.byKey(ValueKey(('document-tab', other.id))),
      );
      final destination = tester.getCenter(
        find.byKey(const ValueKey('document-viewport')),
      );
      final drag = await tester.startGesture(origin);
      await tester.pump(const Duration(milliseconds: 500));
      await drag.moveBy(const Offset(0, 20));
      await tester.pump();
      await drag.moveTo(destination);
      await tester.pump();
      await drag.moveBy(const Offset(0, 3));
      await tester.pump();
      await drag.up();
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
      await tester.tap(find.byKey(ValueKey(('document-tab', other.id))));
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

  testWidgets('pen settings open beside the dock without shifting the page', (
    tester,
  ) async {
    final c = fixture(documents: true, dark: true);
    c.setTool(InkTool.hand);
    addTearDown(c.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await mount(tester, c, const Size(915, 412));
    await selectDocumentGroup(tester, 'ink');
    final pen = find.byTooltip('펜');
    await tester.tap(pen);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('밑줄 자동 인식'), findsNothing);
    final document = find.byKey(const ValueKey('document-viewport'));
    final documentBounds = tester.getRect(document);
    await tester.tap(find.text('도구 설정'));
    await tester.pumpAndSettle();
    expect(find.text('펜 종류'), findsOneWidget);
    final panel = find.byKey(const ValueKey('big-b'));
    expect(tester.getRect(document), documentBounds);
    expect(tester.getRect(panel).right, lessThanOrEqualTo(915));
    expect(tester.getSize(panel).width, 915);
    await captureReview(tester, 'compact-pen-landscape-dark');
    await tester.tap(find.byTooltip('닫기'));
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
  });

  testWidgets(
    'background and grid share paper settings and preserve other documents',
    (tester) async {
      final c = fixture(documents: true);
      final first = c.active!;
      final other = c.addDocument('Second note');
      c.openDocument(first.id);
      addTearDown(c.dispose);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await mount(tester, c, const Size(375, 800));
      await selectDocumentGroup(tester, 'view');
      final viewport = find.byKey(const ValueKey('document-viewport')),
          bounds = tester.getRect(
            find.byKey(const ValueKey('document-viewport')),
          );
      await tapDocumentTool(tester, 'grid');
      await tester.tap(find.text('도구 설정'));
      await tester.pumpAndSettle();
      expect(find.text('그리드 설정'), findsNothing);
      expect(find.text('용지 설정'), findsOneWidget);
      await tester.ensureVisible(find.text('용지 옵션'));
      await tester.tap(find.text('용지 옵션'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byType(DropdownButtonFormField<BackgroundKind>),
      );
      await tester.tap(find.byType(DropdownButtonFormField<BackgroundKind>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('줄').last);
      await tester.pumpAndSettle();
      await captureReview(tester, 'phone-grid-settings');
      await tester.ensureVisible(find.text('이 페이지만'));
      await tester.tap(find.text('이 페이지만'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('적용'));
      await tester.pumpAndSettle();
      expect(first.pages.first.background, BackgroundKind.ruled);
      expect(other.pages.first.background, BackgroundKind.blank);
      expect(tester.getRect(viewport), bounds);
      c.state('hideBackground', true);
      await tester.pumpAndSettle();
      expect(first.pages.first.background, BackgroundKind.ruled);
      c.state('hideBackground', false);
      await tester.pumpAndSettle();
      await captureReview(tester, 'phone-grid-applied');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('left-handed tool panel enters at the left edge', (tester) async {
    final c = fixture(documents: true, left: true, dark: true);
    addTearDown(c.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await mount(tester, c, const Size(915, 412));
    await tester.tap(find.byKey(const ValueKey('open-document-tools')));
    await tester.pumpAndSettle();
    final panel = find.byKey(const ValueKey('big-b'));
    expect(tester.getRect(panel).left, 0);
    await tapDocumentTool(tester, 'highlighter');
    expect(c.tool, InkTool.highlighter);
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
    await captureReview(tester, '00-phone-empty-workspace');
    await tester.tap(find.byTooltip('새 폴더'));
    await tester.pumpAndSettle();
    await captureReview(tester, 'folder-create');
    await tester.tap(find.byTooltip('이모지 선택'));
    await tester.pump(const Duration(milliseconds: 300));
    final deadline = DateTime.now().add(const Duration(seconds: 8));
    while (find.byKey(const Key('emoji-grid')).evaluate().isEmpty &&
        DateTime.now().isBefore(deadline)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 18)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.byKey(const Key('emoji-grid')), findsOneWidget);
    await tester.pumpAndSettle();
    await captureReview(tester, 'folder-emoji');
    await tester.enterText(find.byType(TextField).last, '현미경');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('emoji-🔬')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '연구');
    await tester.tap(find.byTooltip('스틸 블루'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('생성'));
    await tester.pumpAndSettle();
    expect(c.data.nodes.single.folderColorArgb, 0xffa4b5c3);
    expect(
      WorkspaceNode.fromJson(c.data.nodes.single.toJson()).folderColorArgb,
      0xffa4b5c3,
    );
    expect(c.data.nodes.single.name, '연구');
    expect(c.data.nodes.single.emoji, '🔬');
  });

  testWidgets('phone dock and home keep every document tab reachable', (
    tester,
  ) async {
    final c = fixture(documents: true);
    final first = c.active!;
    final second = c.addDocument('Second note');
    c.openDocument(first.id);
    addTearDown(c.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await mount(tester, c, const Size(390, 844));
    expect(find.byTooltip('문서'), findsNothing);
    expect(find.byTooltip('폴더'), findsNothing);
    expect(find.byKey(const ValueKey('main-tools')), findsOneWidget);
    expect(documentTool('move').hitTestable(), findsOneWidget);
    expect(documentTool('insert'), findsOneWidget);
    await selectDocumentGroup(tester, 'insert');
    await tester.ensureVisible(documentTool('equation'));
    await tester.pumpAndSettle();
    expect(documentTool('equation').hitTestable(), findsOneWidget);
    expect(find.text('f(x)'), findsOneWidget);
    await captureReview(tester, 'phone-insert-fx');
    await tester.tap(find.byTooltip('폴더 홈'));
    await tester.pumpAndSettle();
    expect(c.inDocuments, isFalse);
    expect(c.tabs, hasLength(2));
    await captureReview(tester, 'phone-folder-home');
    await tester.tap(find.byTooltip('폴더 홈'));
    await tester.pumpAndSettle();
    expect(c.inDocuments, isFalse);
    await tester.tap(find.byKey(ValueKey(('document-tab', second.id))));
    await tester.pumpAndSettle();
    expect(c.active!.title, 'Second note');
    expect(c.inDocuments, isTrue);
    expect(tester.takeException(), isNull);
  });

  for (final (size, left, dark) in [
    (const Size(800, 1100), false, false),
    (const Size(1100, 800), false, false),
    (const Size(1100, 800), true, true),
    (const Size(900, 1200), false, false),
  ]) {
    testWidgets(
      'tablet tools and page panel on ' +
          size.toString() +
          ' dark=' +
          dark.toString(),
      (tester) async {
        final c = fixture(documents: true, left: left, dark: dark);
        addTearDown(c.dispose);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await mount(tester, c, size);
        final landscape = size.width > size.height;
        final dock = find.byKey(const ValueKey('document-tool-dock'));
        await selectDocumentGroup(tester, 'ink');
        expect(dock, findsOneWidget);
        expect(tester.getSize(dock).height, 92);
        expect(tester.getSize(dock).width, size.width);
        await tester.tap(find.byTooltip('펜'));
        await tester.pumpAndSettle();
        await captureReview(
          tester,
          'tablet-tools-' +
              size.width.toInt().toString() +
              '-' +
              left.toString(),
        );
        await selectDocumentGroup(tester, 'edit');
        await tester.tap(find.byTooltip('페이지'));
        await tester.pumpAndSettle();
        final originalWidth = tester
            .getSize(find.byKey(const ValueKey('big-b')))
            .width;
        await tester.tap(find.byTooltip('페이지 창 확대'));
        await tester.pumpAndSettle();
        if (landscape) {
          expect(
            tester.getSize(find.byKey(const ValueKey('big-b'))).width,
            originalWidth,
          );
        }
        final grid = tester.widget<GridView>(
          find.byKey(const ValueKey('page-thumbnails')),
        );
        expect(
          (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
              .crossAxisCount,
          4,
        );
        await captureReview(
          tester,
          'tablet-pages-' +
              size.width.toInt().toString() +
              '-' +
              left.toString(),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('inline text uses the same dock and commits its style', (
    tester,
  ) async {
    final c = fixture(documents: true);
    addTearDown(c.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await mount(tester, c, const Size(390, 844));
    await selectDocumentGroup(tester, 'text');
    final viewport = tester.getRect(
      find.byKey(const ValueKey('document-viewport')),
    );
    await tester.tapAt(Offset(viewport.center.dx, viewport.top + 220));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '새 본문');
    await tapDocumentTool(tester, 'text-format');
    await tester.tap(find.text('도구 설정'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('굵게'));
    await tester.tap(find.text('굵게'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('닫기'));
    await tester.pumpAndSettle();
    await captureReview(tester, '00-phone-inline-text');
    expect(find.byType(TextField), findsOneWidget);
    final pageWidth = tester
        .getSize(find.byKey(const ValueKey('document-viewport')))
        .width;
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byKey(const ValueKey('document-tool-dock'))).bottom,
      lessThan(565),
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('document-viewport'))).width,
      pageWidth,
    );
    await captureReview(tester, '00-phone-text-inset');
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(
      c.page!.objects.where((object) => object.text == '새 본문').single.bold,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('text formatting affects the selected Korean characters', (
    tester,
  ) async {
    final c = fixture(documents: true);
    addTearDown(c.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await mount(tester, c, const Size(390, 844));
    await selectDocumentGroup(tester, 'text');
    final viewport = tester.getRect(
      find.byKey(const ValueKey('document-viewport')),
    );
    await tester.tapAt(Offset(viewport.center.dx, viewport.top + 220));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    final field = find.byType(TextField);
    await tester.enterText(field, '한글 글자');
    tester.widget<TextField>(field).controller!.selection = const TextSelection(
      baseOffset: 0,
      extentOffset: 2,
    );
    await tapDocumentTool(tester, 'text-format');
    await tester.tap(find.text('도구 설정'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('굵게'));
    await tester.tap(find.text('굵게'));
    await tester.pumpAndSettle();
    expect(
      c.inlineText?.selection,
      const TextSelection(baseOffset: 0, extentOffset: 2),
    );
    c.textSetting('textBackground', 0x66f2d34f);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('닫기'));
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    final object = c.page!.objects.singleWhere(
      (object) => object.text == '한글 글자',
    );
    expect(object.bold, isFalse);
    final spans = [
      {
        'start': 0,
        'end': 2,
        'style': {'textBold': true},
      },
      {
        'start': 0,
        'end': 2,
        'style': {'textBackground': 0x66f2d34f},
      },
    ];
    expect(object.textRuns.map((run) => run.toJson()), spans);
    expect(
      PageObject.fromJson(object.toJson()).textRuns.map((run) => run.toJson()),
      spans,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the live document page opens from the map icon', (tester) async {
    final c = fixture();
    addTearDown(c.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await mount(tester, c, const Size(720, 1000));
    final map = find.byType(MindmapView);
    final file = find.descendant(
      of: map,
      matching: find.text('Lecture 01.pdf'),
    );
    await tester.tap(file);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 55));
    await tester.pump(const Duration(milliseconds: 65));
    final opening = find.byWidgetPredicate(
      (widget) => widget is DocumentOpening && widget.origin != null,
    );
    expect(opening, findsOneWidget);
    expect(map, findsOneWidget);
    await captureReview(tester, '00-tablet-document-opening');
    await tester.pumpAndSettle();
    expect(opening, findsNothing);
    expect(c.inDocuments, isTrue);
    expect(tester.takeException(), isNull);
  });

  test('switching tabs restores the active tool and page selection', () {
    final c = fixture(documents: true);
    addTearDown(c.dispose);
    final first = c.active!;
    final page = first.pages.first;
    c.setTool(InkTool.highlighter);
    c.setting('color', 0xffafc153);
    c.state('toolCategory', 'ink');
    c.selectionFor(first.id, page.id).add(page.strokes.single.id);
    final second = c.addDocument('Second');
    c.setTool(InkTool.shape);
    c.state('toolCategory', 'insert');
    expect(c.selectionFor(second.id, second.pages.first.id), isEmpty);
    c.openDocument(first.id);
    expect(c.tool, InkTool.highlighter);
    expect(c.color, 0xffafc153);
    expect(c.session['toolCategory'], 'ink');
    expect(c.selectionFor(first.id, page.id), {page.strokes.single.id});
    c.openDocument(second.id);
    expect(c.tool, InkTool.shape);
    expect(c.session['toolCategory'], 'insert');
  });

  testWidgets('system back preserves open files before requesting exit', (
    tester,
  ) async {
    final c = fixture(documents: true);
    addTearDown(c.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await mount(tester, c, const Size(390, 844));
    final tabs = List<String>.of(c.tabs);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(c.inDocuments, isFalse);
    expect(c.tabs, tabs);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('앱을 종료할까요?'), findsOneWidget);
    await captureReview(tester, 'phone-exit-confirm');
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(c.tabs, tabs);
  });

  testWidgets('swiping past the last tool browses without switching ink mode', (
    tester,
  ) async {
    final c = fixture(documents: true);
    addTearDown(c.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await mount(tester, c, const Size(390, 844));
    await selectDocumentGroup(tester, 'ink');
    await tester.tap(find.byTooltip('펜'));
    await tester.pumpAndSettle();
    final heldTool = c.tool;
    final dock = find.byKey(const ValueKey('main-tools'));
    final firstDrag = await tester.startGesture(tester.getCenter(dock));
    await firstDrag.moveBy(const Offset(-20, 0));
    await firstDrag.moveBy(const Offset(-270, 0));
    await tester.pump();
    expect(c.session['toolCategory'], 'ink');
    expect(find.text('메모'), findsOneWidget);
    await captureReview(tester, '00-phone-tool-edge');
    await firstDrag.up();
    await tester.pumpAndSettle();
    await tester.ensureVisible(documentTool('equation'));
    await tester.pumpAndSettle();
    expect(documentTool('equation').hitTestable(), findsOneWidget);
    expect(c.tool, heldTool);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'tool settings, paper and export panels use the portrait workspace',
    (tester) async {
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

      Future<void> openTool(String id, String capture) async {
        await tapDocumentTool(tester, id);
        await tester.tap(find.text('도구 설정'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('big-b')), findsOneWidget);
        await captureReview(tester, capture);
      }

      await selectDocumentGroup(tester, 'ink');
      await openTool('pen', '00-pen-settings-empty');
      expect(find.text('시험 필기'), findsNothing);
      expect(find.byTooltip('예시 다시 보기'), findsOneWidget);
      await tester.ensureVisible(find.text('필압').first);
      await tester.tap(find.text('보통'));
      await tester.pumpAndSettle();
      expect(c.settings['penPressure'], 2);
      await captureReview(tester, 'design-pressure-settings');
      await tap('닫기');
      await openTool('highlighter', '00-highlighter-settings');
      expect(find.text('글자 맞춤'), findsOneWidget);
      await tester.tap(find.text('직접 지정'));
      await tester.pumpAndSettle();
      expect(c.settings['highlightAuto'], false);
      await tap('닫기');
      await openTool('laser', 'design-laser-settings');
      expect(find.text('궤적'), findsOneWidget);
      expect(find.text('지속 시간'), findsNothing);
      await tap('닫기');
      await openTool('eraser', 'design-eraser-settings');
      await tap('닫기');
      await selectDocumentGroup(tester, 'insert');
      await openTool('shape', 'design-shape-settings');
      await tap('닫기');
      await openTool('import', 'design-image-tools');
      await tap('닫기');
      await selectDocumentGroup(tester, 'edit');
      await openTool('paper', '00-paper-settings');
      await tester.tap(find.text('A5'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('이 페이지만'));
      await tester.tap(find.text('이 페이지만'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('적용'));
      await tester.pumpAndSettle();
      expect(c.page!.width, closeTo(419.53, .01));
      await tap('공유');
      expect(find.text('파일 저장'), findsOneWidget);
      await captureReview(tester, 'design-export');
      await tap('닫기');
      await tap('설정');
      await tester.pumpAndSettle();
      await captureReview(tester, 'design-settings');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'tool selector resizes, keeps the selection, and returns to the same document',
    (tester) async {
      final c = fixture(documents: true);
      addTearDown(c.dispose);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await mount(tester, c, const Size(390, 844));
      final viewport = find.byKey(const ValueKey('document-viewport'));
      final bounds = tester.getRect(viewport);
      final grip = find.byKey(const ValueKey('b-panel-grip'));
      final panel = find.byKey(const ValueKey('big-b'));
      final mini = find.byKey(const ValueKey('open-document-tools'));
      await tester.drag(mini, const Offset(0, -65));
      await tester.pumpAndSettle();
      final normal = tester.getSize(panel).height;
      await captureReview(tester, 'phone-tool-selector');
      await tester.drag(grip, const Offset(0, -115));
      await tester.pumpAndSettle();
      expect(tester.getSize(panel).height, greaterThan(normal));
      await tapDocumentTool(tester, 'highlighter');
      expect(c.tool, InkTool.highlighter);
      expect(find.text('즐겨찾기').hitTestable(), findsOneWidget);
      await captureReview(tester, 'phone-tool-selector-full');
      await tester.drag(grip, const Offset(0, 110));
      await tester.pumpAndSettle();
      expect(tester.getSize(panel).height, lessThan(500));
      await tester.drag(grip, const Offset(0, 100));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(c.tool, InkTool.highlighter);
      expect(tester.getRect(viewport), bounds);
      expect(documentTool('highlighter').hitTestable(), findsOneWidget);
    },
  );

  testWidgets(
    'reversing a tool swipe reveals the previous tail and the groups cycle',
    (tester) async {
      final c = fixture(documents: true);
      addTearDown(c.dispose);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await mount(tester, c, const Size(390, 844));
      final strip = find.byKey(const ValueKey('main-tools'));
      await tester.drag(strip, const Offset(185, 0));
      await tester.pumpAndSettle();
      expect(c.session['toolCategory'], 'view');
      await tester.drag(strip, const Offset(-185, 0));
      await tester.pumpAndSettle();
      expect(c.session['toolCategory'], 'move');
      await selectDocumentGroup(tester, 'ink');
      final swipe = await tester.startGesture(tester.getCenter(strip));
      await swipe.moveBy(const Offset(140, 0));
      await tester.pump();
      expect(find.text('인식'), findsOneWidget);
      await swipe.cancel();
      await tester.pumpAndSettle();
      expect(c.session['toolCategory'], 'ink');
      await tester.drag(strip, const Offset(185, 0));
      await tester.pumpAndSettle();
      expect(c.session['toolCategory'], 'text');
      expect(documentTool('text-ocr').hitTestable(), findsOneWidget);
      expect(documentTool('text').hitTestable(), findsOneWidget);
    },
  );

  testWidgets(
    'a shape gesture stamps at fixed intervals and undoes as one edit',
    (tester) async {
      final c = fixture(documents: true)..setting('inkInput', 'touch');
      addTearDown(c.dispose);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await mount(tester, c, const Size(390, 844));
      await selectDocumentGroup(tester, 'insert');
      await tapDocumentTool(tester, 'shape');
      c.setting('shape', 'star');
      c.setting('shapeSize', 35.0);
      c.setting('shapeFillet', 9.0);
      await tester.pumpAndSettle();
      final view = tester.getRect(
        find.byKey(const ValueKey('document-viewport')),
      );
      final origin = Offset(view.left + 95, view.top + 200);
      final gesture = await tester.startGesture(origin);
      await gesture.moveBy(const Offset(30, 0));
      await gesture.moveBy(const Offset(110, 0));
      await gesture.up();
      await tester.pumpAndSettle();
      final stamps = c.page!.objects
          .where((object) => object.kind == 'shape')
          .toList();
      expect(stamps.length, greaterThan(3));
      for (var i = 1; i < stamps.length; i++) {
        expect(stamps[i].x - stamps[i - 1].x, closeTo(35 * 1.15, .01));
      }
      expect(PageObject.fromJson(stamps.last.toJson()).fillet, 9);
      await captureReview(tester, 'phone-shape-stamps');
      c.undo();
      await tester.pumpAndSettle();
      expect(
        c.page!.objects.where((object) => object.kind == 'shape'),
        isEmpty,
      );
      final cancelled = await tester.startGesture(origin);
      await cancelled.moveBy(const Offset(110, 0));
      await cancelled.cancel();
      await tester.pumpAndSettle();
      expect(
        c.page!.objects.where((object) => object.kind == 'shape'),
        isEmpty,
      );
    },
  );

  testWidgets(
    'page drag moves the checked set in document order and preserves the current ID',
    (tester) async {
      final c = fixture(documents: true);
      final doc = c.active!;
      doc.pages.addAll([NotePage(), NotePage(), NotePage()]);
      final before = doc.pages.map((page) => page.id).toList();
      doc.pages.first
        ..bookmark = '처음'
        ..script = '대본';
      addTearDown(c.dispose);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await mount(tester, c, const Size(412, 915));
      await selectDocumentGroup(tester, 'edit');
      await tapDocumentTool(tester, 'pages');
      await tester.tap(find.byTooltip('페이지 창 확대'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('2쪽 선택'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('1쪽 선택'));
      await tester.pumpAndSettle();
      final grid = find.byKey(const ValueKey('page-thumbnails'));
      final tiles = find.descendant(
        of: grid,
        matching: find.byType(LongPressDraggable<List<String>>),
      );
      final drag = await tester.startGesture(tester.getCenter(tiles.first));
      await tester.pump(const Duration(milliseconds: 550));
      await drag.moveTo(tester.getCenter(tiles.at(3)));
      await tester.pump(const Duration(milliseconds: 180));
      await captureReview(tester, 'phone-pages-drag');
      await drag.up();
      await tester.pumpAndSettle();
      expect(doc.pages.map((page) => page.id), [
        before[2],
        before[0],
        before[1],
        before[3],
        before[4],
      ]);
      expect(c.page!.id, before[0]);
      expect(c.page!.bookmark, '처음');
      expect(c.page!.script, '대본');
      c.undo();
      await tester.pumpAndSettle();
      expect(c.active!.pages.map((page) => page.id), before);
    },
  );

  testWidgets(
    'a horizontal swipe steps pages only in hand mode and with one finger',
    (tester) async {
      final c = fixture(documents: true)..setTool(InkTool.hand);
      addTearDown(c.dispose);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await mount(tester, c, const Size(412, 915));
      final surface = find.byKey(const ValueKey('document-viewport'));
      final center = tester.getRect(surface).topCenter + const Offset(0, 220);
      await tester.dragFrom(center, const Offset(-125, 0));
      await tester.pumpAndSettle();
      expect(c.pageIndex(), 1);
      c.setTool(InkTool.pen);
      await tester.pumpAndSettle();
      await tester.dragFrom(center, const Offset(125, 0));
      await tester.pumpAndSettle();
      expect(c.pageIndex(), 1);
      c.setTool(InkTool.hand);
      await tester.pumpAndSettle();
      final first = await tester.startGesture(center);
      final second = await tester.startGesture(center + const Offset(-22, 20));
      await first.moveBy(const Offset(125, 0));
      await first.up();
      await second.up();
      await tester.pumpAndSettle();
      expect(c.pageIndex(), 1);
    },
  );
}
