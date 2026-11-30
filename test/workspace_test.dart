import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:align_notes/main.dart';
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
      c.state('bLevel', 2);
      await tester.pumpAndSettle();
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
  testWidgets('dark left-handed document survives phone rotation', (tester) async {
    final c=fixture(documents:true,left:true,dark:true);
    addTearDown(c.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await mount(tester,c,const Size(412,915));
    await captureReview(tester,'phone-dark-left');
    final id=c.activeId;
    tester.view.physicalSize=const Size(915,412);
    await tester.pumpAndSettle();
    await captureReview(tester,'phone-dark-left-landscape');
    expect(c.activeId,id);
    expect(c.leftHand,isTrue);
    final count=c.active!.pages.length;
    c.addPage();await tester.pumpAndSettle();
    expect(c.active!.pages,hasLength(count+1));
    c.undo();await tester.pumpAndSettle();
    expect(c.active!.pages,hasLength(count));
    expect(tester.takeException(),isNull);
  });
  testWidgets('folder creation and navigation are connected', (tester) async {
    final c = WorkspaceController(WorkspaceData());
    addTearDown(c.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await mount(tester, c, const Size(412, 915));
    await tester.tap(find.text('폴더 만들기'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '연구');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(c.data.nodes.single.name, '연구');
  });
}
