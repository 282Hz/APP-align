import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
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
      allowedExtensions: ['pdf', 'pptx', 'png', 'jpg', 'jpeg', 'zip', 'align'],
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
        if (['pdf', 'pptx', 'png', 'jpg', 'jpeg', 'align'].contains(extension))
          await import(
            f.name.split('/').last,
            Uint8List.fromList(f.content),
            insert: insert,
          );
      }
      return null;
    }
    List<NotePage> pages;String? originalPresentation;
    if (ext == 'pdf') {
      pages = await pdfs.importPdf(bytes);
    } else if (ext == 'pptx') {
      originalPresentation=await pdfs.store.putBlob(bytes);
      pages = await PptxService(pdfs.store).import(bytes);
    } else if (['jpg', 'jpeg', 'png'].contains(ext)) {
      final bitmap = await Isolate.run(() => img.decodeImage(bytes));
      if (bitmap == null) throw const FormatException('이미지 해석 실패');
      final normalized = await Isolate.run(
        () => Uint8List.fromList(img.encodePng(bitmap)),
      );
      final hash = await pdfs.store.putBlob(normalized);
      final scale = math.min(1.0, 1000 / bitmap.width);
      final w = bitmap.width * scale, h = bitmap.height * scale;
      pages = [
        NotePage(
          width: w,
          height: h,
          objects: [
            PageObject(
              kind: 'image',
              asset: hash,
              x: 0,
              y: 0,
              width: w,
              height: h,
            ),
          ],
        ),
      ];
    } else {
      throw FormatException('지원하지 않는 형식: $ext');
    }
    if (insert && controller.active != null) {
      if (controller.locked) return null;
      controller.checkpoint();
      controller.active!.pages.insertAll(controller.pageIndex() + 1, pages);
      controller.changed();
      return controller.active;
    }
    final doc=controller.addDocument(name, pages: pages);if(originalPresentation!=null){doc.metadata['originalPresentation']=originalPresentation;doc.metadata['importNotice']='PPTX 기본 객체를 가져왔습니다. 복잡한 서식·차트·효과는 원본과 다를 수 있습니다.';}return doc;
  }

  Future<Uint8List> blank(NotePage p) async {
    final document = pw.Document();
    document.addPage(
      pw.Page(
        pageFormat: pdf.PdfPageFormat(p.width, p.height, marginAll: 0),
        build: (_) => pw.Container(color: pdf.PdfColor.fromInt(p.paperColor)),
      ),
    );
    return document.save();
  }

  Future<Uint8List> exportPdf(NoteDocument document) async {
    final normalized = await pdfs.assemble(document.pages, blank);
    final writer = PdfAnnotations(normalized), ids = writer.pageIds();
    if (ids.length != document.pages.length)
      throw const FormatException('내보내기 페이지 수 불일치');
    for (var i = 0; i < document.pages.length; i++) {
      final p = document.pages[i], annots = <int>[];
      writer.addBackground(ids[i], p);
      for (final s in p.strokes)
        if (s.points.isNotEmpty) annots.add(writer.stroke(s, p.height));
      for (final o in p.objects) {
        int? ap;
        if (o.kind == 'image' && o.asset != null ||
            o.kind == 'text' ||
            o.kind == 'shape') {
          final png = await renderObject(o);
          final image = await Isolate.run(() => img.decodePng(png));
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
    writer.outlines(document.pages, ids);
    return writer.finish();
  }

  Future<Uint8List> renderObject(PageObject object) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final scale=math.min(2.0,math.min(4096/math.max(object.width,object.height),math.sqrt(8000000/(object.width*object.height))));
    canvas.scale(scale);
    if (object.kind == 'image' && object.asset != null) {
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
    } else if (object.kind == 'text') {
      final painter = TextPainter(
        text: TextSpan(
          text: object.text,
          style: TextStyle(
            fontSize: object.fontSize,
            color: Color(object.color),
            height: 1.35,
            fontFamily: object.fontFamily??controller.settings['fontFamily'],
            fontFamilyFallback: const ['Malgun Gothic', 'Noto Sans CJK KR'],
          ),
        ),
        textDirection: TextDirection.ltr,
        textAlign: object.align == 'center'
            ? TextAlign.center
            : object.align == 'right'
            ? TextAlign.right
            : TextAlign.left,
      )..layout(maxWidth: object.width);
      painter.paint(canvas, Offset.zero);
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
    double maxWidth = 1800,
  }) async {
    final scale = math.min(math.min(maxWidth / p.width, 3.0),math.min(8192/math.max(p.width,p.height),math.sqrt(8000000/(p.width*p.height)))),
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
    if (annotations) {
      final clean = WorkspaceController(
        WorkspaceData(settings: controller.settings),
      );
      InkPainter(p, clean).paint(canvas, Size(p.width, p.height));
      clean.dispose();
      for (final object in p.objects.where(
        (o) => o.kind == 'image' && o.asset != null,
      )) {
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
      bytes = await Isolate.run(() {
        final source = img.decodePng(bytes)!;
        return Uint8List.fromList(
          img.encodePng(
            img.copyRotate(source, angle: (p.quarterTurns % 4) * 90),
          ),
        );
      });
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

  Future<Uint8List> exportPptx(NoteDocument doc) =>
      PptxService(pdfs.store)
          .export(doc, (p) => renderPage(p, annotations: false));
  Future<Uint8List> exportImages(NoteDocument doc, {bool jpeg = false}) async {
    final archive = Archive();
    for (var i = 0; i < doc.pages.length; i++) {
      var bytes = await renderPage(doc.pages[i]);
      if (jpeg)
        bytes = await Isolate.run(
          () => Uint8List.fromList(
            img.encodeJpg(img.decodePng(bytes)!, quality: 95),
          ),
        );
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
    for(final doc in controller.data.documents.values){final known=doc.metadata['figures'] as Map?;if(known!=null)hashes.addAll(known.values.whereType<String>());if(doc.metadata['originalPresentation'] is String)hashes.add(doc.metadata['originalPresentation']);}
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
    for(final doc in imported.documents.values){final known=doc.metadata['figures'] as Map?;if(known!=null)required.addAll(known.values.whereType<String>());if(doc.metadata['originalPresentation'] is String)required.add(doc.metadata['originalPresentation']);}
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
