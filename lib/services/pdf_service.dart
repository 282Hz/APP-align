import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:pdfrx/pdfrx.dart' as rx;
import '../models/workspace.dart';
import 'local_store.dart';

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
  final LinkedHashMap<String,Uint8List> _images=LinkedHashMap();
  final Map<String,Future<Uint8List?>> _pending={};
  int _bytes=0;
  static const maxCacheBytes=40*1024*1024;
  PdfService(this.store);
  Future<rx.PdfDocument> source(String hash) => _documents.putIfAbsent(hash,() async {
    try {return await rx.PdfDocument.openFile(store.blobPath(hash));}
    catch(_){_documents.remove(hash);rethrow;}
  });
  Future<List<NotePage>> importPdf(Uint8List bytes) async {
    final hash=await store.putBlob(bytes);
    final doc=await source(hash);
    return [for(var i=0;i<doc.pages.length;i++)NotePage(source:hash,sourcePage:i,
      width:doc.pages[i].width,height:doc.pages[i].height)];
  }
  Future<Uint8List?> render(NotePage p,{double width=1000,Rect? crop}) async {
    if(p.source==null)return null;
    final w=width.clamp(64,2400).round();
    final key='${p.source}:${p.sourcePage}:$w:$crop';
    final cached=_images.remove(key);
    if(cached!=null){_images[key]=cached;return cached;}
    return _pending.putIfAbsent(key,()async {
      try {
        final doc=await source(p.source!);final page=doc.pages[p.sourcePage];
        final scale=w/page.width;
        final area=crop??Rect.fromLTWH(0,0,page.width,page.height);
        final image=await page.render(x:(area.left*scale).round(),y:(area.top*scale).round(),
          width:math.max(1,(area.width*scale).round()),height:math.max(1,(area.height*scale).round()),
          fullWidth:page.width*scale,fullHeight:page.height*scale);
        if(image==null)return null;
        try {
          final bitmap=image.createImageNF();
          final bytes=await Isolate.run(()=>Uint8List.fromList(img.encodePng(bitmap)));
          _images[key]=bytes;_bytes+=bytes.length;
          while(_bytes>maxCacheBytes&&_images.length>1){final old=_images.remove(_images.keys.first)!;_bytes-=old.length;}
          return bytes;
        }finally{image.dispose();}
      }finally{_pending.remove(key);}
    });
  }
  Future<List<TextHit>> text(NotePage p) async {
    if(p.source==null)return [];
    final doc=await source(p.source!);final page=doc.pages[p.sourcePage];
    final text=await page.loadStructuredText();if(text==null)return [];
    return [for(final f in text.fragments)TextHit(f.text,
      Rect.fromLTRB(f.bounds.left,page.height-f.bounds.top,f.bounds.right,page.height-f.bounds.bottom))];
  }
  Future<String?> extractFigure(NotePage p,Rect rect) async {
    final bytes=await render(p,width:math.min(2400,p.width*3),crop:rect);
    return bytes==null?null:store.putBlob(bytes);
  }
  Future<Uint8List> assemble(List<NotePage> pages,Future<Uint8List> Function(NotePage) blank) async {
    final output=await rx.PdfDocument.createNew(sourceName:'align-export');
    final temporary=<rx.PdfDocument>[];
    try {
      final ordered=<rx.PdfPage>[];
      for(final p in pages) {
        rx.PdfPage page;
        if(p.source!=null){page=(await source(p.source!)).pages[p.sourcePage];}
        else {final d=await rx.PdfDocument.openData(await blank(p));temporary.add(d);page=d.pages.first;}
        ordered.add(page.rotatedBy(rx.PdfPageRotation.values[p.quarterTurns%4]));
      }
      output.pages=ordered;
      return await output.encodePdf();
    }finally{await output.dispose();for(final d in temporary){await d.dispose();}}
  }
  Future<ui.Image> decode(Uint8List bytes) async {
    final codec=await ui.instantiateImageCodec(bytes);
    try{return (await codec.getNextFrame()).image;}finally{codec.dispose();}
  }
  Future<void> trim({Set<String> keep=const {}}) async {
    _images.clear();_bytes=0;
    for(final hash in _documents.keys.toList()) {
      if(!keep.contains(hash)){final f=_documents.remove(hash)!;final d=await f;await d.dispose();}
    }
  }
  Future<void> dispose()=>trim();
  File asset(String hash)=>File(store.blobPath(hash));
}
