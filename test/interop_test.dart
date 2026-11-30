import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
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
