import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:ffi';
import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as native;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart' as rx;
import '../models/workspace.dart';
import '../core/image_tasks.dart';
import 'local_store.dart';
import 'ocr_service.dart';
import 'pdf_annotations.dart';
import 'dart:convert';

class TextHit {
  final String text;
  final Rect rect;
  const TextHit(this.text,this.rect);
}

/// One shared source handle. Rendered images use a byte-bounded LRU and all
/// exported/imported source assets are content addressed.
class PdfService {
  final LocalStore store;
  final Map<String,Future<rx.PdfDocument>> _documents={};
  final Map<String,Future<List<TextHit>>> _textCache={};
  final LinkedHashMap<String,Uint8List> _images=LinkedHashMap();
  final Map<String,Future<Uint8List?>> _pending={};
  int _bytes=0;
  final _leases=<String,int>{};
  final _recent=<String,bool>{};
  static const maxCacheBytes=40*1024*1024;
  PdfService(this.store);
  Future<rx.PdfDocument> source(String hash) => _documents.putIfAbsent(hash,() async {
    try {return await rx.PdfDocument.openFile(store.blobPath(hash));}
    catch(_){_documents.remove(hash);rethrow;}
  });
  Future<T> _using<T>(String hash,Future<T> Function(rx.PdfDocument) action) async {
    _leases[hash]=(_leases[hash]??0)+1;_recent.remove(hash);_recent[hash]=true;
    try{return await action(await source(hash));}
    finally{_leases[hash]=(_leases[hash]??1)-1;await _prune();}
  }
  Future<void> _prune()async{
    for(final hash in _recent.keys.toList()){
      if(_documents.length<=4)break;
      if((_leases[hash]??0)>0)continue;
      final future=_documents.remove(hash);_recent.remove(hash);
      if(future!=null){try{await(await future).dispose();}catch(_){}}
    }
  }
  Future<List<NotePage>> importPdf(Uint8List bytes) async {
    final hash=await store.putBlob(bytes);
    return _using(hash,(doc) async {
    final pages=[for(var i=0;i<doc.pages.length;i++)NotePage(source:hash,sourcePage:i,
      width:doc.pages[i].width,height:doc.pages[i].height)];
    final pending=List<rx.PdfOutlineNode>.of(await doc.loadOutline());
    while(pending.isNotEmpty){final entry=pending.removeLast();final destination=entry.dest?.pageNumber;
      if(destination!=null&&destination>0&&destination<=pages.length)pages[destination-1].bookmark??=entry.title;
      pending.addAll(entry.children);
    }
    // PDFium can still open PDF revisions the optional transition reader cannot parse.
    try {
      final reader = PdfAnnotations(bytes);
      final ids = reader.pageIds();
      if (ids.length == pages.length) {
        for (final (index, id) in ids.indexed) {
          reader.readPageTransition(id, pages[index]);
        }
      }
    } on FormatException {
      // Keep the imported document available even without editable transitions.
    }
    return pages;});
  }
  Future<Uint8List?> render(NotePage p,{double width=1000,Rect? crop}) async {
    if(p.source==null)return null;
    final w=width.clamp(64,2400).round();
    final key='${p.source}:${p.sourcePage}:$w:$crop';
    final cached=_images.remove(key);
    if(cached!=null){_images[key]=cached;return cached;}
    return _pending.putIfAbsent(key,()async {
      try {
        return await _using(p.source!,(doc)async {final page=doc.pages[p.sourcePage];
        final scale=w/page.width;
        final area=crop??Rect.fromLTWH(0,0,page.width,page.height);
        final image=await page.render(x:(area.left*scale).round(),y:(area.top*scale).round(),
          width:math.max(1,(area.width*scale).round()),height:math.max(1,(area.height*scale).round()),
          fullWidth:page.width*scale,fullHeight:page.height*scale);
        if(image==null)return null;
        try {
          final bitmap=image.createImageNF();
          final bytes=await encodePngInBackground(bitmap);
          _images[key]=bytes;_bytes+=bytes.length;
          while(_bytes>maxCacheBytes&&_images.length>1){final old=_images.remove(_images.keys.first)!;_bytes-=old.length;}
          return bytes;
        }finally{image.dispose();}});
      }finally{_pending.remove(key);}
    });
  }
  Future<List<TextHit>> text(NotePage p) async {
    if(p.source==null)return [];
    final key='${p.source}:${p.sourcePage}';
    final hits=await _textCache.putIfAbsent(key,()async {
      return _using(p.source!,(doc)async {final page=doc.pages[p.sourcePage];
      final text=await page.loadStructuredText();
      if(text.fragments.isNotEmpty)return [for(final f in text.fragments)TextHit(f.text,f.bounds.toRect(page:page))];
      final cached=File('${store.root.path}/ocr-${p.source}-${p.sourcePage}.json');
      if(await cached.exists()){
        final data=jsonDecode(await cached.readAsString()) as List;
        return [for(final j in data)TextHit(j['text'],Rect.fromLTWH((j['x'] as num).toDouble(),(j['y'] as num).toDouble(),(j['w'] as num).toDouble(),(j['h'] as num).toDouble()))];
      }
      final image=await render(p,width:1600);if(image==null)return <TextHit>[];
      final file=File('${store.root.path}/ocr-${p.source}-${p.sourcePage}.png');await file.writeAsBytes(image);
      try{
        final lines=await OcrService().recognize(file.path),scale=page.width/1600;
        final hits=[for(final line in lines)TextHit(line.text,Rect.fromLTWH(line.rect.left*scale,line.rect.top*scale,line.rect.width*scale,line.rect.height*scale))];
        await cached.writeAsString(jsonEncode(hits.map((h)=>{'text':h.text,'x':h.rect.left,'y':h.rect.top,'w':h.rect.width,'h':h.rect.height}).toList()),flush:true);
        return hits;
      }finally{if(await file.exists())await file.delete();}});
    });
    return [for(final h in hits)TextHit(h.text,Rect.fromLTWH(h.rect.left*p.sourceScale+p.sourceX,h.rect.top*p.sourceScale+p.sourceY,h.rect.width*p.sourceScale,h.rect.height*p.sourceScale))];
  }
  Future<String?> extractFigure(NotePage p,Rect rect) async {
    final sourceRect=Rect.fromLTWH((rect.left-p.sourceX)/p.sourceScale,(rect.top-p.sourceY)/p.sourceScale,rect.width/p.sourceScale,rect.height/p.sourceScale);
    final bytes=await render(p,width:math.min(2400,p.sourceWidth*3),crop:sourceRect);
    return bytes==null?null:store.putBlob(bytes);
  }
  Future<Uint8List> assemble(List<NotePage> pages,Future<Uint8List> Function(NotePage) blank) async {
    final output=await rx.PdfDocument.createNew(sourceName:'align-export');
    final temporary=<rx.PdfDocument>[];
    final held=pages.map((p)=>p.source).whereType<String>().toSet();
    for(final hash in held)_leases[hash]=(_leases[hash]??0)+1;
    try {
      final ordered=<rx.PdfPage>[];
      for(final p in pages) {
        rx.PdfPage page;
        if(p.source!=null){page=(await source(p.source!)).pages[p.sourcePage];}
        else {final d=await rx.PdfDocument.openData(await blank(p));temporary.add(d);page=d.pages.first;}
        ordered.add(page);
      }
      output.pages=ordered;
      await output.assemble();
      await output.useNativeDocumentHandle((handle){
        final api=native.getPdfium();
        final document=native.FPDF_DOCUMENT.fromAddress(handle);
        for(var i=0;i<pages.length;i++){
          final p=pages[i],page=api.FPDF_LoadPage(document,i);
          if(page==nullptr)throw StateError('PDF 페이지 열기 실패');
          final matrix=calloc<native.FS_MATRIX>();
          try {
            final rotation=api.FPDFPage_GetRotation(page);
            final rawWidth=rotation.isOdd?api.FPDF_GetPageHeightF(page):api.FPDF_GetPageWidthF(page),rawHeight=rotation.isOdd?api.FPDF_GetPageWidthF(page):api.FPDF_GetPageHeightF(page);
            double a=1,b=0,cc=0,d=1,e=0,f=0;
            if(rotation==1){a=0;b=-1;cc=1;d=0;f=rawWidth;}
            if(rotation==2){a=-1;b=0;cc=0;d=-1;e=rawWidth;f=rawHeight;}
            if(rotation==3){a=0;b=1;cc=-1;d=0;e=rawHeight;}
            final s=p.source==null?1.0:p.sourceScale,tx=p.source==null?0.0:p.sourceX;
            final ty=p.source==null?0.0:p.height-p.sourceY-p.sourceHeight*s;
            matrix.ref..a=a*s..b=b*s..c=cc*s..d=d*s..e=e*s+tx..f=f*s+ty;
            if(rotation!=0||s!=1||tx!=0||ty!=0){
              if(api.FPDFPage_TransFormWithClip(page,matrix,nullptr)==0)throw StateError('PDF 크기 변환 실패');
              api.FPDFPage_TransformAnnots(page,a*s,b*s,cc*s,d*s,e*s+tx,f*s+ty);
            }
            api.FPDFPage_SetMediaBox(page,0,0,p.width,p.height);
            api.FPDFPage_SetCropBox(page,0,0,p.width,p.height);
            api.FPDFPage_SetRotation(page,p.quarterTurns%4);
          }finally{calloc.free(matrix);api.FPDF_ClosePage(page);}
        }
      });
      await output.reloadPages();
      return await output.encodePdf();
    }finally{await output.dispose();for(final d in temporary){await d.dispose();}for(final hash in held)_leases[hash]=(_leases[hash]??1)-1;await _prune();}
  }
  Future<ui.Image> decode(Uint8List bytes) async {
    final codec=await ui.instantiateImageCodec(bytes);
    try{return (await codec.getNextFrame()).image;}finally{codec.dispose();}
  }
  Future<void> trim({Set<String> keep=const {}}) async {
    _images.clear();_bytes=0;_textCache.clear();
    for(final hash in _documents.keys.toList()) {
      if(!keep.contains(hash)&&(_leases[hash]??0)==0&&!_pending.keys.any((k)=>k.startsWith('$hash:'))){final f=_documents.remove(hash)!;_recent.remove(hash);_leases.remove(hash);final d=await f;await d.dispose();}
    }
  }
  Future<void> dispose()=>trim();
  File asset(String hash)=>File(store.blobPath(hash));
}
