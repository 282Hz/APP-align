import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;

import '../core/ids.dart';
import '../core/document_layout.dart';
import '../core/document_text.dart';
import '../core/image_tasks.dart';
import '../features/document/page_surface.dart';
import '../models/workspace.dart';
import 'pdf_annotations.dart';
import 'pdf_service.dart';
import 'pptx_service.dart';
import 'workspace_controller.dart';

class TransferService {
  final WorkspaceController controller;
  final PdfService pdfs;
  TransferService(this.controller, this.pdfs);
  Future<List<({String name, Uint8List bytes})>> pickFiles() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: [
        'pdf',
        'pptx',
        'png',
        'jpg',
        'jpeg',
        'txt',
        'zip',
        'align',
      ],
    );
    if (result.isEmpty) return [];
    final files = <({String name, Uint8List bytes})>[];
    for (final f in result) {
      final bytes = await f.readAsBytes();
      files.add((name: f.name, bytes: bytes));
    }
    return files;
  }

  Future<NoteDocument?> import(
    String name,
    Uint8List bytes, {
    bool insert = false,
    NoteDocument? target,
  }) async {
    final ext = name.split('.').last.toLowerCase();
    if (ext == 'align') {
      await importWorkspace(bytes);
      return null;
    }
    if (ext == 'zip') {
      final archive = safeZip(bytes);
      for (final f in archive.files.where((f) => f.isFile)) {
        final extension = f.name.split('.').last.toLowerCase();
        if ([
          'pdf',
          'pptx',
          'png',
          'jpg',
          'jpeg',
          'txt',
          'align',
        ].contains(extension))
          await import(
            f.name.split('/').last,
            Uint8List.fromList(f.content),
            insert: insert,
          );
      }
      return null;
    }
    List<NotePage> pages;
    String? originalPresentation, originalText;
    if (ext == 'pdf') {
      pages = await pdfs.importPdf(bytes);
    } else if (ext == 'pptx') {
      originalPresentation = await pdfs.store.putBlob(bytes);
      pages = await PptxService(pdfs.store).import(bytes);
    } else if (ext == 'txt') {
      originalText = utf8
          .decode(bytes, allowMalformed: true)
          .replaceFirst(RegExp('^\uFEFF'), '');
      final page = NotePage();
      final text = PageObject(
        text: originalText.replaceAll('\r\n', '\n'),
        body: true,
        groupId: newId(),
        annotation: true,
        x: 38,
        y: 42,
        width: 519,
        height: 755,
        fontSize: 14,
      );
      final textDocument = NoteDocument(title: name, pages: [page]);
      if (text.text.isEmpty) {
        page.objects.add(text);
      } else {
        reflowBody(textDocument, page, text);
      }
      pages = textDocument.pages;
    } else if (['jpg', 'jpeg', 'png'].contains(ext)) {
      final object = await imageObject(bytes);
      pages = [
        NotePage(width: object.width, height: object.height, objects: [object]),
      ];
    } else {
      throw FormatException('지원하지 않는 형식: $ext');
    }
    if (insert) {
      final document = target ?? controller.active;
      if (document == null ||
          controller.locked ||
          !identical(controller.data.documents[document.id], document))
        return null;
      controller.checkpoint(document.id);
      final index = controller.pageIndex(document.id) + 1;
      document.pages.insertAll(index, pages);
      controller.setPage(index, document.id);
      return document;
    }
    final doc = controller.addDocument(name, pages: pages);
    doc.metadata['originalFormat'] = ext.toUpperCase();
    if (originalText != null) doc.metadata['originalText'] = originalText;
    if (originalPresentation != null) {
      doc.metadata['originalPresentation'] = originalPresentation;
      doc.metadata['originalPageState'] = _pageState(doc);
      doc.metadata['importNotice'] =
          'PPTX 기본 객체를 가져왔습니다. 복잡한 서식·차트·효과는 원본과 다를 수 있습니다.';
    }
    controller.changed();
    return doc;
  }

  Uint8List exportText(NoteDocument document) {
    final segments = <String>[];
    final bodyGroups = <String>{};
    for (final page in document.pages) {
      for (final object in page.objects.where(
        (object) => object.kind == 'text',
      )) {
        final group = object.groupId;
        if (object.body && group != null) {
          if (bodyGroups.add(group))
            segments.add(joinedBody(document, object).text);
        } else {
          segments.add(object.text);
        }
      }
    }
    var text = segments.join('\n');
    final original = document.metadata['originalText'] as String?;
    if (original != null && bodyGroups.isEmpty && segments.isNotEmpty) {
      // Older imports inserted display-only line breaks after 56 graphemes.
      final legacy = <String>[];
      for (final row in original.replaceAll('\r\n', '\n').split('\n')) {
        final characters = row.characters;
        if (characters.isEmpty) legacy.add('');
        for (var i = 0; i < characters.length; i += 56) {
          legacy.add(characters.skip(i).take(56).join());
        }
      }
      if (legacy.join('\n') == text) text = original;
    }
    return Uint8List.fromList(utf8.encode(text));
  }

  Future<PageObject> imageObject(
    Uint8List bytes, {
    Size maxSize = const Size(1000, double.infinity),
  }) async {
    final bitmap = await decodeImageInBackground(bytes);
    if (bitmap == null) throw const FormatException('이미지 해석 실패');
    final scale = math.min(
      1.0,
      math.min(maxSize.width / bitmap.width, maxSize.height / bitmap.height),
    );
    final asset = await pdfs.store.putBlob(await encodePngInBackground(bitmap));
    return PageObject(
      kind: 'image',
      asset: asset,
      x: 0,
      y: 0,
      width: bitmap.width * scale,
      height: bitmap.height * scale,
    );
  }

  Future<Uint8List> blank(
    NotePage p, {
    List<PageObject> text = const [],
    pw.Font? font,
  }) async {
    final document = pw.Document();
    document.addPage(
      pw.Page(
        pageFormat: pdf.PdfPageFormat(p.width, p.height, marginAll: 0),
        build: (_) => pw.Container(
          color: pdf.PdfColor.fromInt(p.paperColor),
          child: pw.Stack(
            children: [
              for (final object in text)
                pw.Positioned(
                  left: object.x,
                  top: object.y,
                  child: pw.SizedBox(
                    width: object.width,
                    height: object.height,
                    child: pw.Text(
                      object.text,
                      style: pw.TextStyle(
                        font: font,
                        fontSize: object.fontSize,
                        color: pdf.PdfColor.fromInt(object.color),
                        lineSpacing: object.fontSize * .18,
                      ),
                      textAlign: switch (object.align) {
                        'right' => pw.TextAlign.right,
                        'center' => pw.TextAlign.center,
                        _ => pw.TextAlign.left,
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    return document.save();
  }

  List<({NotePage page, int slide, int click})> presentationPages(
    NoteDocument document,
  ) {
    final result = <({NotePage page, int slide, int click})>[];
    for (final (index, page) in document.pages.indexed) {
      final steps = <int>[];
      var next = 0;
      while (next < page.effects.length && page.effects[next].automatic) {
        next++;
      }
      steps.add(0);
      if (next > 0 && next == page.effects.length) steps.add(next);
      while (next < page.effects.length) {
        next++;
        while (next < page.effects.length && page.effects[next].automatic) {
          next++;
        }
        steps.add(next);
      }
      for (final (click, step) in steps.indexed) {
        if (page.effects.isEmpty) {
          result.add((page: page, slide: index + 1, click: click));
          continue;
        }
        final frame = NotePage.fromJson(page.toJson())
          ..id = newId()
          ..objects = [];
        if (click > 0) frame.bookmark = null;
        for (final object in page.objects) {
          final state = objectAnimation(object, page, step, -1, 1, true);
          if (state.$1)
            frame.objects.add(
              PageObject.fromJson(object.toJson())..x += state.$3,
            );
        }
        result.add((page: frame, slide: index + 1, click: click));
      }
    }
    return result;
  }

  Future<Uint8List> exportPdf(
    NoteDocument document, {
    GridPreset? grid,
    bool presentationSteps = true,
  }) async {
    final slides =
        document.metadata['originalPresentation'] is String ||
        document.pages.any((p) => p.effects.isNotEmpty);
    final pages = slides && presentationSteps
        ? presentationPages(document).map((entry) => entry.page).toList()
        : document.pages;
    return _exportPdf(pages, presentation: slides, grid: grid);
  }

  Uint8List exportScript(
    NoteDocument document, {
    bool presentationSteps = true,
  }) {
    if (!presentationSteps) {
      return Uint8List.fromList(
        utf8.encode(
          [
            for (final (index, page) in document.pages.indexed)
              '슬라이드 ${index + 1}: ${page.script}',
          ].join('\n\n'),
        ),
      );
    }
    final slides = presentationPages(document);
    final text = [
      for (final (index, entry) in slides.indexed)
        '페이지 ${index + 1} (슬라이드 ${entry.slide}, 클릭 ${entry.click}): ${entry.page.script}',
    ].join('\n\n');
    return Uint8List.fromList(utf8.encode(text));
  }

  Future<Uint8List> exportPresentationBundle(
    NoteDocument document,
    String title, {
    GridPreset? grid,
  }) async {
    final pdfBytes = await exportPdf(document, grid: grid);
    final text = exportScript(document);
    final archive = Archive()
      ..addFile(ArchiveFile('$title.pdf', pdfBytes.length, pdfBytes))
      ..addFile(ArchiveFile('$title.txt', text.length, text));
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  Future<pw.Font?> _presentationFont() async {
    final paths = [
      if (Platform.isWindows)
        '${Platform.environment['WINDIR'] ?? 'C:/Windows'}/Fonts/malgun.ttf',
      if (Platform.isAndroid) '/system/fonts/Roboto-Regular.ttf',
      if (Platform.isLinux) '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
    ];
    for (final path in paths) {
      final file = File(path);
      if (await file.exists())
        return pw.Font.ttf(ByteData.sublistView(await file.readAsBytes()));
    }
    return null;
  }

  Future<Uint8List> _exportPdf(
    List<NotePage> pages, {
    required bool presentation,
    GridPreset? grid,
  }) async {
    final font = presentation ? await _presentationFont() : null;
    // Text that needs shaping or a font not available on this platform retains
    // its existing appearance via the standard page-object annotation.
    final nativeText = <String, List<PageObject>>{
      if (presentation)
        for (final page in pages.where((p) => p.source == null))
          page.id: page.objects
              .where(
                (object) =>
                    object.kind == 'text' &&
                    !object.customText &&
                    object.rotation.abs() < .001 &&
                    (object.text.codeUnits.every(
                          (code) => code == 10 || code >= 32 && code <= 126,
                        ) ||
                        Platform.isWindows &&
                            font != null &&
                            object.text.codeUnits.every(
                              (code) =>
                                  code < 127 ||
                                  code >= 0xac00 && code <= 0xd7a3,
                            )),
              )
              .toList(),
    };
    final normalized = await pdfs.assemble(
      pages,
      (page) => blank(page, text: nativeText[page.id] ?? const [], font: font),
    );
    final writer = PdfAnnotations(normalized), ids = writer.pageIds();
    if (ids.length != pages.length)
      throw const FormatException('내보내기 페이지 수 불일치');
    for (var i = 0; i < pages.length; i++) {
      final p = pages[i], annots = <int>[];
      writer.setPageTransition(ids[i], p);
      writer.addBackground(ids[i], p, grid: grid);
      for (final s in p.strokes)
        if (s.points.isNotEmpty) annots.add(writer.stroke(s, p.height));
      for (final o in p.objects) {
        if (nativeText[p.id]?.contains(o) == true) continue;
        int? ap;
        if (o.hasRasterAppearance ||
            o.kind == 'text' ||
            o.kind == 'memo' ||
            o.kind == 'shape' && (o.rotation.abs() >= .001 || o.customShape)) {
          final png = await renderObject(o);
          final image = await decodeImageInBackground(png);
          if (image != null) {
            final rgb = image.getBytes(order: img.ChannelOrder.rgb);
            final alpha = Uint8List(image.width * image.height);
            var pixel = 0;
            for (final p in image) {
              alpha[pixel++] = p.a.toInt();
            }
            ap = writer.imageAppearance(
              o.width,
              o.height,
              image.width,
              image.height,
              rgb,
              alpha: alpha,
            );
          }
        }
        annots.add(writer.pageObject(o, p.height, appearanceId: ap));
      }
      writer.addToPage(ids[i], annots);
    }
    writer.outlines(pages, ids);
    return writer.finish();
  }

  Future<Uint8List> renderObject(PageObject object) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final scale = math.min(
      2.0,
      math.min(
        4096 / math.max(object.width, object.height),
        math.sqrt(8000000 / (object.width * object.height)),
      ),
    );
    canvas.scale(scale);
    if (object.hasRasterAppearance) {
      final image = await pdfs.decode(
        await pdfs.asset(object.asset!).readAsBytes(),
      );
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        Rect.fromLTWH(0, 0, object.width, object.height),
        Paint(),
      );
      image.dispose();
    } else if (object.kind == 'text' || object.kind == 'memo') {
      if (object.kind == 'memo') {
        final memo = Rect.fromLTWH(
          0,
          0,
          object.collapsed ? 22 : object.width,
          object.collapsed ? 22 : object.height,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(memo, const Radius.circular(5)),
          Paint()..color = const Color(0xffead9a9),
        );
      }
      final painter = TextPainter(
        text: documentTextSpan(
          object.collapsed ? '' : object.text,
          object.textRuns,
          documentTextStyle(
            object,
            fallbackFont: controller.settings['fontFamily'] as String?,
          ),
        ),
        textDirection: TextDirection.ltr,
        textAlign: documentTextAlign(object.align),
      )..layout(maxWidth: object.width);
      painter.paint(canvas, Offset.zero);
      painter.dispose();
    } else if (object.kind == 'shape') {
      InkPainter.drawShape(canvas, object);
    }
    return _pictureBytes(
      recorder,
      math.max(1, (object.width * scale).round()),
      math.max(1, (object.height * scale).round()),
    );
  }

  Future<Uint8List> renderPage(
    NotePage p, {
    bool annotations = true,
    GridPreset? grid,
    double maxWidth = 1800,
  }) async {
    final scale = math.min(
          math.min(maxWidth / p.width, 3.0),
          math.min(
            8192 / math.max(p.width, p.height),
            math.sqrt(8000000 / (p.width * p.height)),
          ),
        ),
        w = (p.width * scale).round(),
        h = (p.height * scale).round();
    final recorder = ui.PictureRecorder(), canvas = Canvas(recorder);
    canvas.scale(scale);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, p.width, p.height),
      Paint()..color = Color(p.paperColor),
    );
    final original = await pdfs.render(p, width: w.toDouble());
    if (original != null) {
      final image = await pdfs.decode(original);
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        Rect.fromLTWH(
          p.sourceX,
          p.sourceY,
          p.sourceWidth * p.sourceScale,
          p.sourceHeight * p.sourceScale,
        ),
        Paint(),
      );
      image.dispose();
    }
    PaperPainter(p).paint(canvas, Size(p.width, p.height));
    if (grid != null && p.background == BackgroundKind.blank)
      GridPainter(
        grid,
        pageWidth: p.width,
      ).paint(canvas, Size(p.width, p.height));
    if (annotations) {
      final clean = WorkspaceController(
        WorkspaceData(settings: controller.settings),
      );
      InkPainter(p, clean).paint(canvas, Size(p.width, p.height));
      clean.dispose();
      for (final object in p.objects.where((o) => o.hasRasterAppearance)) {
        final image = await pdfs.decode(
          await pdfs.asset(object.asset!).readAsBytes(),
        );
        canvas.save();
        canvas.translate(object.rect.center.dx, object.rect.center.dy);
        canvas.rotate(object.rotation);
        canvas.drawImageRect(
          image,
          Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
          Rect.fromCenter(
            center: Offset.zero,
            width: object.width,
            height: object.height,
          ),
          Paint(),
        );
        canvas.restore();
        image.dispose();
      }
    }
    var bytes = await _pictureBytes(recorder, w, h);
    if (annotations && p.quarterTurns % 4 != 0) {
      bytes = await rotatePngInBackground(bytes, p.quarterTurns);
    }
    return bytes;
  }

  Future<Uint8List> _pictureBytes(
    ui.PictureRecorder recorder,
    int width,
    int height,
  ) async {
    final picture = recorder.endRecording(),
        image = await picture.toImage(
          width.clamp(1, 8192),
          height.clamp(1, 8192),
        );
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('이미지 출력 실패');
      return data.buffer.asUint8List();
    } finally {
      image.dispose();
      picture.dispose();
    }
  }

  String _pageState(NoteDocument document) => sha256
      .convert(
        utf8.encode(
          jsonEncode([for (final page in document.pages) page.toJson()]),
        ),
      )
      .toString();

  Future<Uint8List> exportPptx(NoteDocument doc, {GridPreset? grid}) async {
    final original = doc.metadata['originalPresentation'];
    if (grid == null &&
        original is String &&
        doc.metadata['originalPageState'] == _pageState(doc)) {
      final file = pdfs.asset(original);
      if (await file.exists()) return file.readAsBytes();
    }
    return PptxService(pdfs.store).export(
      doc,
      (p) => renderPage(p, annotations: false, grid: grid),
      renderObject: renderObject,
    );
  }

  Future<Uint8List> exportImages(
    NoteDocument doc, {
    bool jpeg = false,
    GridPreset? grid,
    double maxWidth = 1800,
  }) async {
    final archive = Archive();
    for (var i = 0; i < doc.pages.length; i++) {
      var bytes = await renderPage(
        doc.pages[i],
        grid: grid,
        maxWidth: maxWidth,
      );
      if (jpeg) bytes = await pngToJpegInBackground(bytes);
      archive.addFile(
        ArchiveFile(
          '${(i + 1).toString().padLeft(3, '0')}.${jpeg ? 'jpg' : 'png'}',
          bytes.length,
          bytes,
        ),
      );
    }
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  Future<void> saveAs(String name, Uint8List bytes) async {
    await FilePicker.saveFile(
      dialogTitle: '내보내기',
      fileName: safeFilename(name),
      bytes: bytes,
    );
  }

  Future<Uint8List> exportWorkspace() async {
    final data = controller.data.toJson(), archive = Archive();
    final encoded = utf8.encode(jsonEncode(data));
    archive.addFile(ArchiveFile('workspace.json', encoded.length, encoded));
    final hashes = <String>{};
    for (final doc in controller.data.documents.values)
      for (final p in doc.pages) {
        if (p.source != null) hashes.add(p.source!);
        for (final o in p.objects) if (o.asset != null) hashes.add(o.asset!);
      }
    for (final doc in controller.data.documents.values) {
      final known = doc.metadata['figures'] as Map?;
      if (known != null) hashes.addAll(known.values.whereType<String>());
      if (doc.metadata['originalPresentation'] is String)
        hashes.add(doc.metadata['originalPresentation']);
    }
    for (final f in controller.data.figures) hashes.addAll(f.assets);
    for (final hash in hashes) {
      final bytes = await File(pdfs.store.blobPath(hash)).readAsBytes();
      archive.addFile(ArchiveFile('blobs/$hash', bytes.length, bytes));
    }
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  Future<void> importWorkspace(Uint8List bytes) async {
    final zip = safeZip(bytes),
        manifest = zip.files
            .where((f) => f.name == 'workspace.json')
            .firstOrNull;
    if (manifest == null) throw const FormatException('Align 원본 manifest 누락');
    final imported = WorkspaceData.fromJson(
      jsonDecode(utf8.decode(manifest.content)),
    );
    final blobEntries = {
      for (final f in zip.files.where((f) => f.name.startsWith('blobs/')))
        f.name.substring(6): f,
    };
    final required = <String>{};
    for (final doc in imported.documents.values)
      for (final p in doc.pages) {
        if (p.source != null) required.add(p.source!);
        for (final o in p.objects) if (o.asset != null) required.add(o.asset!);
      }
    for (final doc in imported.documents.values) {
      final known = doc.metadata['figures'] as Map?;
      if (known != null) required.addAll(known.values.whereType<String>());
      if (doc.metadata['originalPresentation'] is String)
        required.add(doc.metadata['originalPresentation']);
    }
    for (final f in imported.figures) required.addAll(f.assets);
    // Validate the complete archive before publishing any workspace changes.
    for (final hash in required) {
      final f = blobEntries[hash];
      if (f == null || sha256.convert(f.content).toString() != hash)
        throw const FormatException('Align 첨부 파일 검증 실패');
    }
    for (final hash in required)
      await pdfs.store.putBlob(Uint8List.fromList(blobEntries[hash]!.content));
    final nodeIds = {for (final n in imported.nodes) n.id: newId()},
        docIds = {for (final d in imported.documents.values) d.id: newId()};
    for (final d in imported.documents.values) {
      final old = d.id;
      d.id = docIds[old]!;
      controller.data.documents[d.id] = d;
    }
    for (final n in imported.nodes) {
      final old = n.id;
      n.id = nodeIds[old]!;
      n.parentId = nodeIds[n.parentId] ?? controller.folderId;
      n.documentId = docIds[n.documentId];
      controller.data.nodes.add(n);
    }
    for (final f in imported.figures) {
      f.id = newId();
      controller.data.figures.add(f);
    }
    controller.changed();
    await controller.flush();
  }
}

String safeFilename(String name) =>
    name.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_');
