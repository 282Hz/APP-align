import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../models/workspace.dart';

/// Adds standard annotations without rasterizing source PDF pages. Input is
/// first normalized with PDFium's nonincremental writer by ExportService.
/// This deliberately rejects xref streams/encryption instead of corrupting them.
class PdfAnnotations {
  final Uint8List original;
  final _zoteroInkKeys = <String>{};
  late String text;
  final offsets=<int,int>{},generations=<int,int>{},objects=<int,String>{};
  late int root,size,previous;
  PdfAnnotations(this.original) {
    text=latin1.decode(original);
    final start=RegExp(r'startxref\s+(\d+)\s+%%EOF').allMatches(text).lastOrNull;
    if(start==null)throw const FormatException('PDF 교차 참조를 읽을 수 없습니다.');
    previous=int.parse(start.group(1)!);
    final xref=text.substring(previous);
    if(!xref.startsWith('xref'))throw const FormatException('이 PDF의 교차 참조 스트림 내보내기는 아직 지원하지 않습니다. Align 원본 형식으로 저장하세요.');
    final trailerStart=xref.indexOf('trailer');
    if(trailerStart<0)throw const FormatException('PDF trailer 누락');
    final lines=xref.substring(4,trailerStart).trim().split(RegExp(r'\r?\n'));
    var i=0;
    while(i<lines.length){final head=lines[i++].trim().split(RegExp(r'\s+'));if(head.length!=2)continue;
      final first=int.parse(head[0]),count=int.parse(head[1]);
      for(var n=0;n<count&&i<lines.length;n++){
        final entry=lines[i++].trim().split(RegExp(r'\s+'));
        if(entry.length>=3&&entry[2]=='n'){offsets[first+n]=int.parse(entry[0]);generations[first+n]=int.parse(entry[1]);}
      }
    }
    final trailer=xref.substring(trailerStart);
    if(RegExp(r'/Encrypt\b').hasMatch(trailer))throw const FormatException('암호화 PDF는 주석 내보내기 전에 보호를 해제해야 합니다.');
    root=int.parse(RegExp(r'/Root\s+(\d+)\s+\d+\s+R').firstMatch(trailer)!.group(1)!);
    size=int.parse(RegExp(r'/Size\s+(\d+)').firstMatch(trailer)!.group(1)!);
  }
  String object(int id) {
    if(objects.containsKey(id))return objects[id]!;
    final at=offsets[id];if(at==null)throw FormatException('PDF 객체 $id 누락');
    final start=text.indexOf('obj',at)+3,end=text.indexOf('endobj',start);
    if(start<3||end<0)throw const FormatException('잘못된 PDF 객체');
    return text.substring(start,end).trim();
  }
  int add(String value){final id=size++;objects[id]=value;generations[id]=0;return id;}
  String ref(int id)=>'$id ${generations[id]??0} R';
  void update(int id,String value){objects[id]=value;}
  String inject(String dictionary,String value) {
    final end=dictionary.lastIndexOf('>>');if(end<0)throw const FormatException('PDF 사전 누락');
    return '${dictionary.substring(0,end)} $value ${dictionary.substring(end)}';
  }
  List<int> pageIds() {
    final result=<int>[],seen=<int>{};
    void visit(int id){if(!seen.add(id))throw const FormatException('PDF 페이지 순환');
      final obj=object(id);
      if(RegExp(r'/Type\s*/Page\b').hasMatch(obj)){result.add(id);return;}
      final kids=RegExp(r'/Kids\s*\[([^\]]*)\]',dotAll:true).firstMatch(obj);
      if(kids!=null)for(final match in RegExp(r'(\d+)\s+\d+\s+R').allMatches(kids.group(1)!))visit(int.parse(match.group(1)!));
    }
    final pages=RegExp(r'/Pages\s+(\d+)\s+\d+\s+R').firstMatch(object(root));
    if(pages==null)throw const FormatException('PDF 페이지 트리 누락');visit(int.parse(pages.group(1)!));return result;
  }
  static final _transitionObject =
      RegExp(r'/Trans\s*(<<[^<>]*>>|\d+\s+\d+\s+R)');

  void readPageTransition(int pageId, NotePage page) {
    final reference = _transitionObject.firstMatch(object(pageId))?.group(1);
    if (reference == null) return;
    final dictionary = reference.startsWith('<<')
        ? reference
        : object(int.parse(reference.split(RegExp(r'\s+')).first));
    final style = RegExp(r'/S\s*/(\w+)').firstMatch(dictionary)?.group(1);
    page.transition = switch (style) {
      'Fade' => PageTransition.fade,
      'Push' => PageTransition.push,
      'Wipe' => PageTransition.wipe,
      'Dissolve' => PageTransition.dissolve,
      _ => PageTransition.none,
    };
    if (page.transition == PageTransition.none) return;
    final seconds = double.tryParse(
      RegExp(r'/D\s+([\d.]+)').firstMatch(dictionary)?.group(1) ?? '',
    ) ?? 1;
    page.transitionMilliseconds = (seconds * 1000).round().clamp(0, 60000);
  }

  void setPageTransition(int pageId, NotePage page) {
    final original = object(pageId);
    final dictionary = original.replaceFirst(_transitionObject, '');
    if (page.transition == PageTransition.none) {
      if (page.transitionEdited && original != dictionary) update(pageId, dictionary);
      return;
    }
    final name = switch (page.transition) {
      PageTransition.fade => 'Fade',
      PageTransition.push => 'Push',
      PageTransition.wipe => 'Wipe',
      PageTransition.dissolve => 'Dissolve',
      PageTransition.none => 'R',
    };
    final seconds = page.transitionMilliseconds / 1000;
    update(pageId, inject(dictionary, '/Trans << /S /$name /D $seconds >>'));
  }

  String rgb(int color)=>'${((color>>16)&255)/255} ${((color>>8)&255)/255} ${(color&255)/255}';
  String unicode(String value)=>'<FEFF${value.codeUnits.map((v)=>v.toRadixString(16).padLeft(4,'0')).join()}>';
  int stream(String dictionary,List<int> bytes)=>add('<< $dictionary /Length ${bytes.length} >>\nstream\n${latin1.decode(bytes)}\nendstream');
  int appearance(double width,double height,String commands,{String resources='<< >>'})=>stream('/Type /XObject /Subtype /Form /FormType 1 /BBox [0 0 $width $height] /Resources $resources',latin1.encode(commands));
  int imageAppearance(double width,double height,int pixelWidth,int pixelHeight,Uint8List rgbBytes,{Uint8List? alpha}) {
    final mask=alpha==null?null:stream('/Type /XObject /Subtype /Image /Width $pixelWidth /Height $pixelHeight /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /FlateDecode',zlib.encode(alpha));
    final image=stream('/Type /XObject /Subtype /Image /Width $pixelWidth /Height $pixelHeight /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode ${mask==null?'':'/SMask ${ref(mask)}'}',zlib.encode(rgbBytes));
    return appearance(width,height,'q $width 0 0 $height 0 0 cm /Im0 Do Q',resources:'<< /XObject << /Im0 ${ref(image)} >> >>');
  }
  void addToPage(int pageId,List<int> annotations) {
    if(annotations.isEmpty)return;
    var dictionary=object(pageId);
    final annots=RegExp(r'/Annots\s*(\[[^\]]*\]|\d+\s+\d+\s+R)',dotAll:true).firstMatch(dictionary);
    var existing='';
    if(annots!=null){final value=annots.group(1)!;
      existing=value.startsWith('[')?value.substring(1,value.length-1):object(int.parse(value.split(RegExp(r'\s+')).first)).replaceFirst('[','').replaceFirst(']','');
      dictionary=dictionary.replaceRange(annots.start,annots.end,'');
    }
    update(pageId,inject(dictionary,'/Annots [$existing ${annotations.map(ref).join(' ')}]'));
  }
  void addBackground(int pageId,NotePage page, {GridPreset? grid}) {
    if(page.background==BackgroundKind.blank && grid == null)return;
    final step=page.backgroundSpacing;
    final h=page.height,w=page.width,b=StringBuffer('q .75 .82 .86 RG .5 w\n');
    if(page.background==BackgroundKind.dotted){for(var x=step;x<w;x+=step)for(var y=step;y<h;y+=step)b.writeln('$x ${h-y} 1 1 re f');}
    else if (page.background != BackgroundKind.blank) {
      for(var y=step*2;y<h-20;y+=step)b.writeln('20 ${h-y} m ${w-20} ${h-y} l S');
      if(page.background==BackgroundKind.grid)for(var x=step;x<w;x+=step)b.writeln('$x 20 m $x ${h-20} l S');
      if(page.background==BackgroundKind.cornell)b.writeln('${w*.25} 100 m ${w*.25} ${h-20} l S 20 100 m ${w-20} 100 l S');
    }
    if (grid != null && page.background == BackgroundKind.blank) {
      final step = grid.mm * 72 / 25.4;
      b.writeln('.75 .71 .64 RG .4 w');
      for (var y = step; y < h; y += step) { b.writeln('0 ${h - y} m $w ${h - y} l S'); }
      if (grid.square) {
        for (var x = step; x < w; x += step) { b.writeln('$x 0 m $x $h l S'); }
      }
    }
    b.write('Q');
    final content=stream('',latin1.encode(b.toString()));
    var dictionary=object(pageId);final existing=RegExp(r'/Contents\s*(\[[^\]]*\]|\d+\s+\d+\s+R)',dotAll:true).firstMatch(dictionary);
    final previous=existing?.group(1)?.replaceAll('[','').replaceAll(']','')??'';
    if(existing!=null)dictionary=dictionary.replaceRange(existing.start,existing.end,'');
    update(pageId,inject(dictionary,'/Contents [$previous ${ref(content)}]'));
  }
  String _zoteroInkKey(String strokeId) {
    // Zotero recognizes standard Ink annotations when they carry this key.
    // Keep the original Align ID in /NM for other PDF readers.
    const alphabet = '23456789ABCDEFGHIJKLMNPQRSTUVWXYZ';
    for (var copy = 0; ; copy++) {
      final seed = copy == 0 ? strokeId : '$strokeId:$copy';
      final bytes = sha256.convert(utf8.encode(seed)).bytes;
      final key = bytes.take(8).map((byte) => alphabet[byte % alphabet.length]).join();
      if (_zoteroInkKeys.add(key)) return key;
    }
  }

  int stroke(InkStroke s,double pageHeight) {
    final highlight=s.tool==InkTool.highlighter,underline=s.tool==InkTool.underline;
    final width=s.width;
    var r=s.bounds.inflate(math.max(width,2));if(r.width<1||r.height<1)r=r.inflate(1);
    final pdfRect='${r.left} ${pageHeight-r.bottom} ${r.right} ${pageHeight-r.top}';
    final commands=StringBuffer('q ${rgb(s.color)} RG $width w 1 J 1 j ');
    if(highlight)commands.write('/GS0 gs ');
    if(s.points.length==1){final p=s.points.first;commands.write('${p.x-r.left} ${r.bottom-p.y} m ${p.x-r.left+.01} ${r.bottom-p.y} l ');}
    else for(var i=0;i<s.points.length;i++){final p=s.points[i];commands.write('${p.x-r.left} ${r.bottom-p.y} ${i==0?'m':'l'} ');}
    commands.write('S Q');
    final ap=appearance(r.width,r.height,commands.toString(),resources:highlight?'<< /ExtGState << /GS0 << /Type /ExtGState /CA ${s.opacity} /ca ${s.opacity} /BM /Multiply >> >> >>':'<< >>');
    final coords=(s.points.length==1?[s.points.first,s.points.first]:s.points).map((p)=>'${p.x} ${pageHeight-p.y}').join(' ');
    final quadRect=s.bounds.inflate(math.max(width-s.width,0)/2);
    final subtype=highlight?'Highlight':underline?'Underline':'Ink';
    final quad=(highlight||underline)?'/QuadPoints [${quadRect.left} ${pageHeight-quadRect.top} ${quadRect.right} ${pageHeight-quadRect.top} ${quadRect.left} ${pageHeight-quadRect.bottom} ${quadRect.right} ${pageHeight-quadRect.bottom}]':'/InkList [[$coords]]';
    final zoteroKey = highlight || underline ? '' : '/Zotero:Key (${_zoteroInkKey(s.id)})';
    return add('<< /Type /Annot /Subtype /$subtype /Rect [$pdfRect] /NM ${unicode(s.id)} $zoteroKey /C [${rgb(s.color)}] /CA ${highlight? s.opacity:1} /BS << /W $width /S /S >> $quad /F 4 /AP << /N ${ref(ap)} >> >>');
  }
  int pageObject(PageObject o,double pageHeight,{int? appearanceId}) {
    final r=o.rect,pdfRect='${r.left} ${pageHeight-r.bottom} ${r.right} ${pageHeight-r.top}';
    final shape=o.kind=='shape',mask=o.kind=='mask',text=o.kind=='text';
    int? ap=appearanceId;
    if(ap==null&&(shape||mask)) {
      var cmd='q ${rgb(mask?0xffffffff:o.color)} ${mask?'rg':'RG'} ${o.lineWidth} w ';
      final fill = o.fillColor;
      final draw = fill == null ? 'S' : 'B';
      if (fill != null && !mask) cmd += '${rgb(fill)} rg ';
      if(mask)cmd+='0 0 ${o.width} ${o.height} re f';
      else if(o.shape=='line'||o.shape=='arrow') {
        cmd += '0 ${o.height} m ${o.width} 0 l ';
        if (o.shape == 'arrow') {
          final angle = math.atan2(o.height, o.width);
          for (final delta in [-.5, .5]) {
            cmd += '${o.width - 14 * math.cos(angle + delta)} ${14 * math.sin(angle + delta)} m ${o.width} 0 l ';
          }
        }
        cmd += 'S';
      } else if(o.shape=='circle'){
        final x=o.width/2,y=o.height/2,k=.5522848;
        cmd+='$x 0 m ${x+x*k} 0 ${2*x} ${y-y*k} ${2*x} $y c ${2*x} ${y+y*k} ${x+x*k} ${2*y} $x ${2*y} c ${x-x*k} ${2*y} 0 ${y+y*k} 0 $y c 0 ${y-y*k} ${x-x*k} 0 $x 0 c $draw';
      } else if (['triangle', 'star', 'polygon', 'hexagon'].contains(o.shape)) {
        final count = switch (o.shape) {'triangle' => 3, 'star' => 10, 'hexagon' => 6, _ => 5};
        for (var i = 0; i < count; i++) {
          final angle = -math.pi / 2 + i * math.pi * 2 / count;
          final radius = o.shape == 'star' && i.isOdd ? .381966 : 1;
          final x = o.width / 2 * (1 + math.cos(angle) * radius);
          final y = o.height / 2 * (1 - math.sin(angle) * radius);
          cmd += '$x $y ${i == 0 ? 'm' : 'l'} ';
        }
        cmd += 'h $draw';
      } else {
        cmd += '0 0 ${o.width} ${o.height} re $draw';
      }
      ap=appearance(o.width,o.height,'$cmd Q');
    }
    final subtype=text?'FreeText':shape?(o.shape=='circle'?'Circle':'Square'):'Stamp';
    return add('<< /Type /Annot /Subtype /$subtype /Rect [$pdfRect] /NM ${unicode(o.id)} /F 4 /C [${rgb(o.color)}] ${text?'/Contents ${unicode(o.text)} /DA (/Helv ${o.fontSize} Tf ${rgb(o.color)} rg)':''} ${ap==null?'':'/AP << /N ${ref(ap)} >>'} >>');
  }
  void outlines(List<NotePage> pages,List<int> ids) {
    final indices=[for(var i=0;i<pages.length;i++)if(pages[i].bookmark!=null)i];if(indices.isEmpty)return;
    final parent=add(''),items=[for(final _ in indices)add('')];
    for(var k=0;k<indices.length;k++){
      final i=indices[k];update(items[k],'<< /Title ${unicode(pages[i].bookmark!)} /Parent ${ref(parent)} /Dest [${ref(ids[i])} /Fit] ${k>0?'/Prev ${ref(items[k-1])}':''} ${k+1<items.length?'/Next ${ref(items[k+1])}':''} >>');
    }
    update(parent,'<< /Type /Outlines /First ${ref(items.first)} /Last ${ref(items.last)} /Count ${items.length} >>');
    var catalog=object(root).replaceAll(RegExp(r'/Outlines\s+\d+\s+\d+\s+R'),'');
    catalog=inject(catalog,'/Outlines ${ref(parent)}');update(root,catalog);
  }
  Uint8List finish() {
    final result=BytesBuilder(copy:false)..add(original)..add(latin1.encode('\n'));
    final written=<int,int>{};
    final ids=objects.keys.toList()..sort();
    for(final id in ids){written[id]=result.length;result.add(latin1.encode('$id ${generations[id]??0} obj\n${objects[id]}\nendobj\n'));}
    final start=result.length;final xref=StringBuffer('xref\n');
    for(final id in ids)xref.write('$id 1\n${written[id]!.toString().padLeft(10,'0')} ${(generations[id]??0).toString().padLeft(5,'0')} n \n');
    xref.write('trailer\n<< /Size $size /Root ${ref(root)} /Prev $previous >>\nstartxref\n$start\n%%EOF\n');
    result.add(latin1.encode(xref.toString()));return result.takeBytes();
  }
}
