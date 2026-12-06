import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:image/image.dart' as img;
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart' as rx;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf/pdf.dart';
import 'package:align_notes/models/workspace.dart';
import 'package:align_notes/services/local_store.dart';
import 'package:align_notes/services/pdf_service.dart';
import 'package:align_notes/services/transfer_service.dart';
import 'package:align_notes/services/workspace_controller.dart';
import 'package:align_notes/services/pptx_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('PDF preserves original text and exports selectable annotations and outline', () async {
    final dir = await Directory.systemTemp.createTemp('align-pdf-');
    final store = LocalStore(dir), pdf = PdfService(LocalStore(dir));
    final c = WorkspaceController(WorkspaceData());
    try {
      rx.Pdfrx.cacheDirectoryPath = dir.path;
      await rx.pdfrxFlutterInitialize();
      final original = pw.Document()
        ..addPage(
          pw.Page(
            pageFormat: PdfPageFormat.a4,
            build: (_) => pw.Text('Original scientific content 282Hz'),
          ),
        );
      final originalBytes = await original.save();
      final pages = await pdf.importPdf(originalBytes),
          doc = c.addDocument('fixture.pdf', pages: pages);
      pages.single.bookmark = 'Introduction';
      pages.single.script = 'Speaker notes must not be in the PDF body';
      // Exercise the service's background PNG path with a live PDF handle.
      final preview=await pdf.render(pages.single,width:300);
      expect(preview,isNotNull);
      expect(img.decodePng(preview!)!.width,300);
      pages.single.objects.add(PageObject(text:'Editable note',x:40,y:220));
      pages.single.objects.add(PageObject(text: 'Styled note', x: 40, y: 280,
        textRuns: const [DocumentTextRun(0, 6, {'textBold': true, 'textColor': 0xff315f8a})]));

      pages.single.strokes.add(
        InkStroke(
          tool: InkTool.pen,
          color: 0xff29333d,
          width: 2,
          points: const [InkPoint(40, 160, .5, 0), InkPoint(200, 180, .8, 10)],
        ),
      );
      pages.single.strokes.add(
        InkStroke(
          tool: InkTool.highlighter,
          color: 0xfff2d34f,
          width: 14,
          points: const [InkPoint(40, 80, .5, 0), InkPoint(200, 80, .5, 10)],
        ),
      );
      pages.single.strokes.add(
        InkStroke(
          tool: InkTool.underline,
          color: 0xff29333d,
          width: 1.5,
          points: const [InkPoint(40, 100, .5, 0), InkPoint(200, 100, .5, 10)],
        ),
      );
      final transfer = TransferService(c, pdf),
          bytes = await transfer.exportPdf(doc),
          text = latin1.decode(bytes);
      expect(text, contains('/Subtype /Ink'));
      expect(text, matches(RegExp(r'/Zotero:Key \([2-9A-NP-Z]{8}\)')));
      expect(text, contains('/Subtype /Highlight'));
      expect(text, contains('/Subtype /Underline'));
      expect(text, contains('/Type /Outlines'));
      final reopened = await rx.PdfDocument.openData(bytes);
      try {
        expect(reopened.pages.length, 1);
        final extracted = await reopened.pages.single.loadText();
        expect(extracted!.fullText, contains('Original scientific content'));
        expect((await reopened.loadOutline()).length, 1);
        final bitmap = await reopened.pages.single.render(
          width: 300,
          height: 420,
        );
        expect(bitmap, isNotNull);
        bitmap?.dispose();
      } finally {
        await reopened.dispose();
      }
      final output = Platform.environment['UI_REVIEW_DIR'];
      if (output != null) {
        await Directory(output).create(recursive: true);
        await File('$output/interop.pdf').writeAsBytes(bytes);
      }
      final untouched = await File(store.blobPath(pages.single.source!))
          .readAsBytes();
      expect(untouched, originalBytes);
    } finally {
      await pdf.dispose();
      c.dispose();
      await dir.delete(recursive: true);
    }
  });
  test('PPTX click effects generate matching PDF pages and TXT entries', () async {
    final dir = await Directory.systemTemp.createTemp('align-click-export-');
    final store = LocalStore(dir);
    final pdf = PdfService(store);
    final c = WorkspaceController(WorkspaceData());
    try {
      rx.Pdfrx.cacheDirectoryPath = dir.path;
      await rx.pdfrxFlutterInitialize();
      final first = PageObject(text: 'First reveal', x: 20, y: 80);
      final second = PageObject(text: 'Second reveal', x: 20, y: 130);
      final slide = NotePage(
        script: '실제 발표 대본',
        objects: [PageObject(text: 'Always visible', x: 20, y: 20), first, second],
        effects: [PageEffect(objectId: first.id, kind: EffectKind.appear),
          PageEffect(objectId: second.id, kind: EffectKind.fade)],
      );
      final pptx = PptxService(store);
      final bytes = await pptx.export(NoteDocument(title: 'Clicks', pages: [slide]), (_) async => null);
      final imported = await pptx.import(bytes);
      expect(imported.single.effects.map((effect) => effect.kind), [EffectKind.appear, EffectKind.fade]);
      final doc = c.addDocument('Clicks.pptx', pages: imported);
      final service = TransferService(c, pdf);
      final out = await rx.PdfDocument.openData(await service.exportPdf(doc));
      try {
        expect(out.pages, hasLength(3));
        final text = [for (final page in out.pages) (await page.loadText())!.fullText];
        expect(text.first, contains('Always visible'));
        expect(text.first, isNot(contains('First reveal')));
        expect(text[1], contains('First reveal'));
        expect(text[1], isNot(contains('Second reveal')));
        expect(text.last, contains('Second reveal'));
        final lines = utf8.decode(service.exportScript(doc));
        expect(lines, contains('페이지 3 (슬라이드 1, 클릭 2): 실제 발표 대본'));
      } finally {
        await out.dispose();
      }
    } finally {
      await pdf.dispose();
      c.dispose();
      await dir.delete(recursive: true);
    }
  });

  test('images import and export after rotation with live service state',()async {
    final dir=await Directory.systemTemp.createTemp('align-image-');
    final store=LocalStore(dir), c=WorkspaceController(WorkspaceData());
    final pdf=PdfService(store);
    final transfer=TransferService(c,pdf);
    try {
      final source=img.Image(width:40,height:20)..setPixelRgba(4,4,255,200,50,255);
      final doc=(await transfer.import('fixture.png',Uint8List.fromList(img.encodePng(source))))!;
      expect(doc.pages.single.width,40);
      expect(doc.pages.single.height,20);
      expect(doc.pages.single.objects.single.asset,isNotNull);
      doc.pages.single.quarterTurns=1;
      final png=img.decodePng(await transfer.renderPage(doc.pages.single,maxWidth:40))!;
      expect(png.width,20);
      expect(png.height,40);
      final archive=ZipDecoder().decodeBytes(await transfer.exportImages(doc,jpeg:true));
      expect(archive.files.single.name,'001.jpg');
      final jpeg=img.decodeJpg(archive.files.single.content)!;
      expect(jpeg.height,greaterThan(jpeg.width));
    } finally {
      await pdf.dispose();
      c.dispose();
      await dir.delete(recursive:true);
    }
  });
  test(
    'PPTX contains independent objects, notes, timing and valid relationships',
    () async {
      final dir = await Directory.systemTemp.createTemp('align-pptx-');
      try {
        final service = PptxService(LocalStore(dir)),
            object = PageObject(text: '연구 발표\nIndependent editable text');
        final page = NotePage(
          script: '페이지별 대본',
          objects: [object],
          effects: [PageEffect(objectId: object.id, kind: EffectKind.fade)],
        );
        page.strokes.add(
          InkStroke(
            tool: InkTool.pen,
            color: 0xff29333d,
            width: 2,
            points: const [InkPoint(20, 20, .5, 0), InkPoint(60, 60, .5, 1)],
          ),
        );
        final bytes = await service.export(
          NoteDocument(
            title: 'interop',
            pages: [page, NotePage(width: 960, height: 540)],
          ),
          (_) async => null,
        );
        final zip = ZipDecoder().decodeBytes(bytes),
            files = {for (final f in zip.files) f.name: utf8.decode(f.content)};
        expect(
          files['ppt/slides/slide1.xml'],
          contains('Independent editable text'),
        );
        expect(files['ppt/slides/slide1.xml'], contains('<p:timing>'));
        expect(files['ppt/slides/slide1.xml'], contains('<a:custGeom>'));
        expect(files['ppt/notesSlides/notesSlide1.xml'], contains('페이지별 대본'));
        final imported = await service.import(bytes);
        expect(imported.length, 2);
        expect(imported.first.script, contains('페이지별 대본'));
        expect(
          imported.first.objects.any((o) => o.text.contains('연구 발표')),
          true,
        );
        final output = Platform.environment['UI_REVIEW_DIR'];
        if (output != null) {
          await Directory(output).create(recursive: true);
          await File('$output/interop.pptx').writeAsBytes(bytes);
        }
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );
}
