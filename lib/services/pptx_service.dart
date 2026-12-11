import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:xml/xml.dart';
import '../models/workspace.dart';
import 'local_store.dart';

String escapeXml(String s)=>s.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');
const _a='http://schemas.openxmlformats.org/drawingml/2006/main',_p='http://schemas.openxmlformats.org/presentationml/2006/main',_r='http://schemas.openxmlformats.org/officeDocument/2006/relationships';
String _xml(String s)=>'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>$s';
String _rels(List<String> entries)=>_xml('<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">${entries.join()}</Relationships>');
String _rel(String id,String kind,String target)=>'<Relationship Id="$id" Type="$_r/$kind" Target="$target"/>';
String _color(int c)=>(c&0xffffff).toRadixString(16).padLeft(6,'0').toUpperCase();
int _emu(double p)=>(p*12700).round();

class PptxService {
  final LocalStore store;
  PptxService(this.store);
  Future<Uint8List> export(NoteDocument doc,Future<Uint8List?> Function(NotePage) sourceImage, {Future<Uint8List> Function(PageObject)? renderObject}) async {
    final zip=Archive(),overrides=<String>[];
    void put(String path,String data)=>zip.addFile(ArchiveFile(path,utf8.encode(data).length,utf8.encode(data)));
    void binary(String path,Uint8List bytes)=>zip.addFile(ArchiveFile(path,bytes.length,bytes));
    const width=960.0,height=540.0;
    final slideIds=<String>[],presentationRels=<String>[];
    for(var i=0;i<doc.pages.length;i++) {
      final page=doc.pages[i],n=i+1,rels=<String>[],shapes=<String>[];
      var nextId=2;
      final scale=math.min(width/page.displayWidth,height/page.displayHeight);
      final dx=(width-page.displayWidth*scale)/2,dy=(height-page.displayHeight*scale)/2;
      // One DrawingML group retains the page coordinate system and page rotation.
      final ids=<String,int>{};
      String xfrm(double x,double y,double w,double h,{double rotation=0})=>'<a:xfrm rot="${(rotation*180/math.pi*60000).round()}"><a:off x="${_emu(x)}" y="${_emu(y)}"/><a:ext cx="${_emu(w)}" cy="${_emu(h)}"/></a:xfrm>';
      void picture(String file,Uint8List bytes,double x,double y,double w,double h,{double rotation=0,String? objectId}) {
        if(bytes.length>2&&bytes[0]==255&&bytes[1]==216)file=file.replaceAll('.png','.jpg');
        final id=nextId++,rid='rId${rels.length+1}';binary('ppt/media/$file',bytes);rels.add(_rel(rid,'image','../media/$file'));
        if(objectId!=null)ids[objectId]=id;
        shapes.add('<p:pic><p:nvPicPr><p:cNvPr id="$id" name="${escapeXml(objectId??file)}"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed="$rid"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr>${xfrm(x,y,w,h,rotation:rotation)}<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr></p:pic>');
      }
      final source=await sourceImage(page);
      if(source!=null)picture('page$n.png',source,0,0,page.width,page.height);
      for(final o in page.objects) {
        final id=nextId++;ids[o.id]=id;
        if (renderObject != null && (o.kind == 'memo' || o.kind == 'shape' && o.customShape || o.kind == 'text' && o.customText)) {
          picture('object-$n-$id.png', await renderObject(o), o.x, o.y, o.width, o.height,
            rotation: o.rotation, objectId: o.id);
          continue;
        }
        if(o.hasRasterAppearance){picture('object-$n-$id.png',await storeFile(o.asset!),o.x,o.y,o.width,o.height,rotation:o.rotation,objectId:o.id);continue;}
        final name=escapeXml(o.id),x=xfrm(o.x,o.y,o.width,o.height,rotation:o.rotation);
        final geom=switch(o.shape){'circle'=>'ellipse','triangle'=>'triangle','star'=>'star5','hexagon'=>'hexagon','polygon'=>'pentagon','arrow'=>'rightArrow',_=>'rect'};
        final style=o.kind=='mask'?'<a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill><a:ln><a:noFill/></a:ln>':o.kind=='shape'?'<a:noFill/><a:ln w="${_emu(o.lineWidth)}"><a:solidFill><a:srgbClr val="${_color(o.color)}"/></a:solidFill></a:ln>':'<a:noFill/><a:ln><a:noFill/></a:ln>';
        final paragraphs=o.text.split('\n').map((line)=>'<a:p><a:pPr algn="${o.align=='center'?'ctr':o.align=='right'?'r':'l'}"/><a:r><a:rPr lang="ko-KR" sz="${(o.fontSize*100).round()}"><a:solidFill><a:srgbClr val="${_color(o.color)}"/></a:solidFill><a:latin typeface="${escapeXml(o.fontFamily??'Malgun Gothic')}"/><a:ea typeface="${escapeXml(o.fontFamily??'Malgun Gothic')}"/></a:rPr><a:t>${escapeXml(line)}</a:t></a:r><a:endParaRPr lang="ko-KR"/></a:p>').join();
        shapes.add('<p:sp><p:nvSpPr><p:cNvPr id="$id" name="$name"/><p:cNvSpPr txBox="${o.kind=='text'?1:0}"/><p:nvPr/></p:nvSpPr><p:spPr>$x<a:prstGeom prst="$geom"><a:avLst/></a:prstGeom>$style</p:spPr>${o.kind=='text'?'<p:txBody><a:bodyPr wrap="square"/><a:lstStyle/>$paragraphs</p:txBody>':''}</p:sp>');
      }
      for(final ink in page.strokes) {
        if(ink.points.isEmpty)continue;
        final id=nextId++,r=ink.bounds.inflate(.1),highlight=ink.tool==InkTool.highlighter;
        final path=StringBuffer('<a:moveTo><a:pt x="${_emu(ink.points.first.x-r.left)}" y="${_emu(ink.points.first.y-r.top)}"/></a:moveTo>');
        for(final point in ink.points.skip(1))path.write('<a:lnTo><a:pt x="${_emu(point.x-r.left)}" y="${_emu(point.y-r.top)}"/></a:lnTo>');
        shapes.add('<p:sp><p:nvSpPr><p:cNvPr id="$id" name="${ink.id}"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr>${xfrm(r.left,r.top,r.width,r.height)}<a:custGeom><a:avLst/><a:gdLst/><a:ahLst/><a:cxnLst/><a:rect l="0" t="0" r="r" b="b"/><a:pathLst><a:path w="${_emu(r.width)}" h="${_emu(r.height)}" fill="none">$path</a:path></a:pathLst></a:custGeom><a:noFill/><a:ln w="${_emu(ink.width)}" cap="rnd"><a:solidFill><a:srgbClr val="${_color(ink.color)}">${highlight?'<a:alpha val="${(ink.opacity * 100000).round()}"/>':''}</a:srgbClr></a:solidFill></a:ln></p:spPr></p:sp>');
      }
      final layoutRid='rId${rels.length+1}';rels.add(_rel(layoutRid,'slideLayout','../slideLayouts/slideLayout1.xml'));
      if(page.script.isNotEmpty){final notesRid='rId${rels.length+1}';rels.add(_rel(notesRid,'notesSlide','../notesSlides/notesSlide$n.xml'));
        put('ppt/notesSlides/notesSlide$n.xml',_xml('<p:notes xmlns:a="$_a" xmlns:r="$_r" xmlns:p="$_p"><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/><p:sp><p:nvSpPr><p:cNvPr id="2" name="Notes"/><p:cNvSpPr/><p:nvPr><p:ph type="body" idx="1"/></p:nvPr></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/>${page.script.split('\n').map((s)=>'<a:p><a:r><a:t>${escapeXml(s)}</a:t></a:r></a:p>').join()}</p:txBody></p:sp></p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:notes>'));
        put('ppt/notesSlides/_rels/notesSlide$n.xml.rels',_rels([_rel('rId1','slide','../slides/slide$n.xml'),_rel('rId2','notesMaster','../notesMasters/notesMaster1.xml')]));
        overrides.add('<Override PartName="/ppt/notesSlides/notesSlide$n.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.notesSlide+xml"/>');}
      final group='<p:grpSp><p:nvGrpSpPr><p:cNvPr id="100000" name="Align page"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm rot="${page.quarterTurns*5400000}"><a:off x="${_emu(dx+(page.displayWidth-page.width)*scale/2)}" y="${_emu(dy+(page.displayHeight-page.height)*scale/2)}"/><a:ext cx="${_emu(page.width*scale)}" cy="${_emu(page.height*scale)}"/><a:chOff x="0" y="0"/><a:chExt cx="${_emu(page.width)}" cy="${_emu(page.height)}"/></a:xfrm></p:grpSpPr>${shapes.join()}</p:grpSp>';
      final timing=_timing(page,ids);
      final transition=_transition(page);
      put('ppt/slides/slide$n.xml',_xml('<p:sld xmlns:a="$_a" xmlns:r="$_r" xmlns:p="$_p"><p:cSld><p:bg><p:bgPr><a:solidFill><a:srgbClr val="${_color(page.paperColor)}"/></a:solidFill><a:effectLst/></p:bgPr></p:bg><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>$group</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>$transition$timing</p:sld>'));
      put('ppt/slides/_rels/slide$n.xml.rels',_rels(rels));
      overrides.add('<Override PartName="/ppt/slides/slide$n.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>');
      slideIds.add('<p:sldId id="${256+i}" r:id="rId$n"/>');presentationRels.add(_rel('rId$n','slide','slides/slide$n.xml'));
    }
    put('_rels/.rels',_rels([_rel('rId1','officeDocument','ppt/presentation.xml')]));
    presentationRels.add(_rel('rIdMaster','slideMaster','slideMasters/slideMaster1.xml'));
    put('ppt/_rels/presentation.xml.rels',_rels(presentationRels));
    put('ppt/presentation.xml',_xml('<p:presentation xmlns:a="$_a" xmlns:r="$_r" xmlns:p="$_p"><p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rIdMaster"/></p:sldMasterIdLst><p:sldIdLst>${slideIds.join()}</p:sldIdLst><p:sldSz cx="${_emu(width)}" cy="${_emu(height)}" type="screen16x9"/><p:notesSz cx="6858000" cy="9144000"/></p:presentation>'));
    final emptyTree='<p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/></p:spTree>';
    final clrMap='<p:clrMap accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" bg1="lt1" bg2="lt2" folHlink="folHlink" hlink="hlink" tx1="dk1" tx2="dk2"/>';
    put('ppt/slideMasters/slideMaster1.xml',_xml('<p:sldMaster xmlns:a="$_a" xmlns:r="$_r" xmlns:p="$_p"><p:cSld>$emptyTree</p:cSld>$clrMap<p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst><p:txStyles><p:titleStyle/><p:bodyStyle/><p:otherStyle/></p:txStyles></p:sldMaster>'));
    put('ppt/slideMasters/_rels/slideMaster1.xml.rels',_rels([_rel('rId1','slideLayout','../slideLayouts/slideLayout1.xml'),_rel('rId2','theme','../theme/theme1.xml')]));
    put('ppt/slideLayouts/slideLayout1.xml',_xml('<p:sldLayout xmlns:a="$_a" xmlns:r="$_r" xmlns:p="$_p" type="blank" preserve="1"><p:cSld name="Blank">$emptyTree</p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>'));
    put('ppt/slideLayouts/_rels/slideLayout1.xml.rels',_rels([_rel('rId1','slideMaster','../slideMasters/slideMaster1.xml')]));
    put('ppt/notesMasters/notesMaster1.xml',_xml('<p:notesMaster xmlns:a="$_a" xmlns:r="$_r" xmlns:p="$_p"><p:cSld>$emptyTree</p:cSld>$clrMap<p:notesStyle/></p:notesMaster>'));
    put('ppt/notesMasters/_rels/notesMaster1.xml.rels',_rels([_rel('rId1','theme','../theme/theme1.xml')]));
    put('ppt/theme/theme1.xml',_xml('<a:theme xmlns:a="$_a" name="Align"><a:themeElements><a:clrScheme name="Align">${{'dk1':'29333D','lt1':'FFFFFF','dk2':'29333D','lt2':'FAFBFC','accent1':'F2D34F','accent2':'A8D8ED','accent3':'96C4AB','accent4':'E0AFCB','accent5':'B9A4D3','accent6':'E9B58F','hlink':'17618A','folHlink':'70549E'}.entries.map((e)=>'<a:${e.key}><a:srgbClr val="${e.value}"/></a:${e.key}>').join()}</a:clrScheme><a:fontScheme name="Align"><a:majorFont><a:latin typeface="Malgun Gothic"/><a:ea typeface="Malgun Gothic"/><a:cs typeface="Arial"/></a:majorFont><a:minorFont><a:latin typeface="Malgun Gothic"/><a:ea typeface="Malgun Gothic"/><a:cs typeface="Arial"/></a:minorFont></a:fontScheme><a:fmtScheme name="Align"><a:fillStyleLst>${List.filled(3,'<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>').join()}</a:fillStyleLst><a:lnStyleLst>${List.filled(3,'<a:ln w="12700"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln>').join()}</a:lnStyleLst><a:effectStyleLst>${List.filled(3,'<a:effectStyle><a:effectLst/></a:effectStyle>').join()}</a:effectStyleLst><a:bgFillStyleLst>${List.filled(3,'<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>').join()}</a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>'));
    put('[Content_Types].xml',_xml('<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/><Default Extension="jpg" ContentType="image/jpeg"/><Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/><Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml"/><Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml"/><Override PartName="/ppt/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/><Override PartName="/ppt/notesMasters/notesMaster1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.notesMaster+xml"/>${overrides.join()}</Types>'));
    return Uint8List.fromList(ZipEncoder().encode(zip));
  }
  Future<Uint8List> storeFile(String hash)=>storeBlobRead(hash);
  Future<Uint8List> storeBlobRead(String hash) async => (await _readFile(store.blobPath(hash)));
  Future<Uint8List> _readFile(String path) async {
    // Kept in this service to avoid loading all source blobs during assembly.
    return File(path).readAsBytes();
  }
  String _transition(NotePage page) {
    final effect = switch (page.transition) {
      PageTransition.none => '',
      PageTransition.fade => '<p:fade/>',
      PageTransition.push => '<p:push dir="l"/>',
      PageTransition.wipe => '<p:wipe dir="r"/>',
      PageTransition.dissolve => '<p:dissolve/>',
    };
    if (effect.isEmpty) return '';
    final speed = page.transitionMilliseconds <= 250
        ? 'fast' : page.transitionMilliseconds <= 500 ? 'med' : 'slow';
    return '<p:transition spd="$speed" advClick="1">$effect</p:transition>';
  }

  String _timing(NotePage page,Map<String,int> ids) {
    if(page.effects.isEmpty)return '';
    var id=2;final effects=<String>[];
    for(final effect in page.effects){final target=ids[effect.objectId];if(target==null)continue;
      final outer=id++,inner=id++,behavior=id++;
      final common='<p:cBhvr><p:cTn id="$behavior" dur="${effect.kind==EffectKind.fade || effect.kind==EffectKind.move ? effect.milliseconds : 1}" fill="hold"/><p:tgtEl><p:spTgt spid="$target"/></p:tgtEl>${effect.kind==EffectKind.appear||effect.kind==EffectKind.disappear?'<p:attrNameLst><p:attrName>style.visibility</p:attrName></p:attrNameLst>':''}</p:cBhvr>';
      final action=switch(effect.kind){
        EffectKind.fade=>'<p:animEffect transition="in" filter="fade">$common</p:animEffect>',
        EffectKind.move=>'<p:animMotion origin="layout" path="M -0.1 0 L 0 0 E" pathEditMode="relative">$common</p:animMotion>',
        _=>'<p:set>$common<p:to><p:strVal val="${effect.kind==EffectKind.disappear?'hidden':'visible'}"/></p:to></p:set>'};
      effects.add('<p:par><p:cTn id="$outer" fill="hold"><p:stCondLst><p:cond delay="${effect.automatic?'0':'indefinite'}"/></p:stCondLst><p:childTnLst><p:par><p:cTn id="$inner" fill="hold" nodeType="${effect.automatic?'afterEffect':'clickEffect'}"><p:stCondLst><p:cond delay="0"/></p:stCondLst><p:childTnLst>$action</p:childTnLst></p:cTn></p:par></p:childTnLst></p:cTn></p:par>');
    }
    return '<p:timing><p:tnLst><p:par><p:cTn id="1" dur="indefinite" restart="never" nodeType="tmRoot"><p:childTnLst><p:seq concurrent="1" nextAc="seek"><p:cTn id="100001" dur="indefinite" nodeType="mainSeq"><p:childTnLst>${effects.join()}</p:childTnLst></p:cTn><p:prevCondLst><p:cond evt="onPrev" delay="0"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:prevCondLst><p:nextCondLst><p:cond evt="onNext" delay="0"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:nextCondLst></p:seq></p:childTnLst></p:cTn></p:par></p:tnLst></p:timing>';
  }
  Future<List<NotePage>> import(Uint8List bytes) async {
    final archive=safeZip(bytes),files={for(final f in archive.files)f.name:Uint8List.fromList(f.content)};
    XmlDocument? xml(String path)=>files[path]==null?null:XmlDocument.parse(utf8.decode(files[path]!));
    final presentation=xml('ppt/presentation.xml');if(presentation==null)throw const FormatException('PPTX presentation 누락');
    final size=presentation.descendants.whereType<XmlElement>().where((e)=>e.name.local=='sldSz').firstOrNull;
    final width=(double.tryParse(size?.getAttribute('cx')??'')??12192000)/12700,height=(double.tryParse(size?.getAttribute('cy')??'')??6858000)/12700;
    final relationships=xml('ppt/_rels/presentation.xml.rels')!.descendants.whereType<XmlElement>().where((e)=>e.name.local=='Relationship');
    final targets={for(final e in relationships)e.getAttribute('Id')!:e.getAttribute('Target')!};
    final pages=<NotePage>[];
    for(final slideId in presentation.descendants.whereType<XmlElement>().where((e)=>e.name.local=='sldId')){
      final rid=slideId.getAttribute('id',namespace:_r),target=targets[rid];if(target==null)continue;
      final path=normalizePart('ppt',target),slide=xml(path);if(slide==null)continue;
      final page=NotePage(width:width,height:height);
      final transition = slide.rootElement.childElements
          .where((element) => element.name.local == 'transition').firstOrNull;
      page.transition = switch (transition?.childElements.firstOrNull?.name.local) {
        'fade' => PageTransition.fade,
        'push' => PageTransition.push,
        'wipe' => PageTransition.wipe,
        'dissolve' => PageTransition.dissolve,
        _ => PageTransition.none,
      };
      page.transitionMilliseconds = switch (transition?.getAttribute('spd')) {
        'fast' => 250, 'slow' => 1000, _ => 500,
      };
      final parent=path.substring(0,path.lastIndexOf('/')),filename=path.split('/').last;
      final relDoc=xml('$parent/_rels/$filename.rels');
      final rels={for(final e in relDoc?.descendants.whereType<XmlElement>().where((e)=>e.name.local=='Relationship')??<XmlElement>[])
        if(e.getAttribute('TargetMode')!='External')e.getAttribute('Id')!:e.getAttribute('Target')!};
      final objectIds = <String, String>{};
      for(final element in slide.descendants.whereType<XmlElement>().where((e)=>e.name.local=='sp'||e.name.local=='pic')) {
        final shapeId = element.descendants.whereType<XmlElement>()
            .where((e) => e.name.local == 'cNvPr').firstOrNull?.getAttribute('id');
        final before = page.objects.length;
        final xfrm=element.descendants.whereType<XmlElement>().where((e)=>e.name.local=='xfrm').firstOrNull;
        final off=xfrm?.childElements.where((e)=>e.name.local=='off').firstOrNull,ext=xfrm?.childElements.where((e)=>e.name.local=='ext').firstOrNull;
        double attr(XmlElement? e,String a,double fallback)=>(double.tryParse(e?.getAttribute(a)??'')??fallback)/12700;
        var x=attr(off,'x',0),y=attr(off,'y',0),w=attr(ext,'cx',3175000),h=attr(ext,'cy',1143000);
        var inheritedScale=1.0,rotation=(double.tryParse(xfrm?.getAttribute('rot')??'0')??0)/60000*math.pi/180;
        for(final ancestor in element.ancestors.whereType<XmlElement>().where((e)=>e.name.local=='grpSp')){
          final properties=ancestor.childElements.where((e)=>e.name.local=='grpSpPr').firstOrNull;
          final transform=properties?.childElements.where((e)=>e.name.local=='xfrm').firstOrNull;
          if(transform==null)continue;
          XmlElement? child(String name)=>transform.childElements.where((e)=>e.name.local==name).firstOrNull;
          final gx=attr(child('off'),'x',0),gy=attr(child('off'),'y',0),gw=attr(child('ext'),'cx',12700),gh=attr(child('ext'),'cy',12700);
          final cx=attr(child('chOff'),'x',0),cy=attr(child('chOff'),'y',0),cw=attr(child('chExt'),'cx',12700),ch=attr(child('chExt'),'cy',12700);
          if(cw<=0||ch<=0)continue;
          final sx=gw/cw,sy=gh/ch;inheritedScale*=math.sqrt(sx.abs()*sy.abs());
          x=gx+(x-cx)*sx;y=gy+(y-cy)*sy;w*=sx.abs();h*=sy.abs();
          final angle=(double.tryParse(transform.getAttribute('rot')??'0')??0)/60000*math.pi/180;
          if(angle!=0){final dx=x+w/2-(gx+gw/2),dy=y+h/2-(gy+gh/2);x=gx+gw/2+dx*math.cos(angle)-dy*math.sin(angle)-w/2;y=gy+gh/2+dx*math.sin(angle)+dy*math.cos(angle)-h/2;rotation+=angle;}
        }
        final custom=element.descendants.whereType<XmlElement>().where((e)=>e.name.local=='custGeom').firstOrNull;
        if(custom!=null){
          final colorElement=element.descendants.whereType<XmlElement>().where((e)=>e.name.local=='srgbClr').firstOrNull;
          final line=element.descendants.whereType<XmlElement>().where((e)=>e.name.local=='ln').firstOrNull;
          final color=0xff000000|(int.tryParse(colorElement?.getAttribute('val')??'29333D',radix:16)??0x29333d);
          for(final path in custom.descendants.whereType<XmlElement>().where((e)=>e.name.local=='path')){
            final pw=double.tryParse(path.getAttribute('w')??'')??12700,ph=double.tryParse(path.getAttribute('h')??'')??12700;if(pw<=0||ph<=0)continue;
            final points=<InkPoint>[];
            for(final command in path.childElements){
              final values=command.childElements.where((e)=>e.name.local=='pt').toList();
              for(final point in values){final px=(double.tryParse(point.getAttribute('x')??'0')??0)/pw*w-w/2,py=(double.tryParse(point.getAttribute('y')??'0')??0)/ph*h-h/2;
                points.add(InkPoint(x+w/2+px*math.cos(rotation)-py*math.sin(rotation),y+h/2+px*math.sin(rotation)+py*math.cos(rotation),.5,points.length));}
              if(command.name.local=='close'&&points.isNotEmpty)points.add(points.first);
            }
            if(points.isNotEmpty)page.strokes.add(InkStroke(tool:InkTool.pen,color:color,width:(double.tryParse(line?.getAttribute('w')??'25400')??25400)/12700*inheritedScale,points:points));
          }continue;
        }

        if(element.name.local=='pic') {
          final blip=element.descendants.whereType<XmlElement>().where((e)=>e.name.local=='blip').firstOrNull;
          final ref=rels[blip?.getAttribute('embed',namespace:_r)];if(ref==null)continue;
          final data=files[normalizePart(parent,ref)];if(data==null)continue;
          final hash=await store.putBlob(data);page.objects.add(PageObject(kind:'image',asset:hash,x:x,y:y,width:w,height:h,rotation:rotation));
        }else{
          final paragraphs=element.descendants.whereType<XmlElement>().where((e)=>e.name.local=='p'&&e.name.namespaceUri==_a);
          final text=paragraphs.map((p)=>p.descendants.whereType<XmlElement>().where((e)=>e.name.local=='t').map((e)=>e.innerText).join()).join('\n');
          final geom=element.descendants.whereType<XmlElement>().where((e)=>e.name.local=='prstGeom').firstOrNull;
          final run=element.descendants.whereType<XmlElement>().where((e)=>e.name.local=='rPr').firstOrNull;
          final color=element.descendants.whereType<XmlElement>().where((e)=>e.name.local=='srgbClr').firstOrNull;
          page.objects.add(PageObject(kind:text.isNotEmpty?'text':'shape',text:text,shape:geom?.getAttribute('prst')=='ellipse'?'circle':'rectangle',x:x,y:y,width:w,height:h,
            fontSize:(double.tryParse(run?.getAttribute('sz')??'')??1800)/100*inheritedScale,color:0xff000000|(int.tryParse(color?.getAttribute('val')??'29333D',radix:16)??0x29333d),
            rotation:rotation));
        }
        if (shapeId != null && page.objects.length > before) objectIds[shapeId] = page.objects.last.id;
      }
      page.effects.addAll(_readEffects(slide, objectIds));
      final notes=rels.values.where((v)=>v.contains('notesSlide')).firstOrNull;
      if(notes!=null){final n=xml(normalizePart(parent,notes));page.script=n?.descendants.whereType<XmlElement>().where((e)=>e.name.local=='t').map((e)=>e.innerText).join('\n')??'';}
      pages.add(page);
    }
    if(pages.isEmpty)throw const FormatException('PPTX 슬라이드 없음');return pages;
  }
  Iterable<PageEffect> _readEffects(XmlDocument slide, Map<String, String> objectIds) sync* {
    final timing = slide.descendants.whereType<XmlElement>().where((e) => e.name.local == 'timing').firstOrNull;
    if (timing == null) return;
    for (final node in timing.descendants.whereType<XmlElement>()) {
      if (node.name.local != 'cTn') continue;
      final type = node.getAttribute('nodeType');
      if (type != 'clickEffect' && type != 'withEffect' && type != 'afterEffect') continue;
      final preset = node.getAttribute('presetClass');
      final presetId = node.getAttribute('presetID');
      for (final action in node.descendants.whereType<XmlElement>()) {
        final actionType = action.name.local;
        if (!['set', 'animEffect', 'animMotion'].contains(actionType)) continue;
        final owner = action.ancestors.whereType<XmlElement>().where((ancestor) {
          final kind = ancestor.getAttribute('nodeType');
          return kind == 'clickEffect' || kind == 'withEffect' || kind == 'afterEffect';
        }).firstOrNull;
        if (owner != node) continue;
        final target = action.descendants.whereType<XmlElement>()
          .where((e) => e.name.local == 'spTgt').firstOrNull?.getAttribute('spid');
        final id = objectIds[target];
        if (id == null) continue;
        final values = action.descendants.whereType<XmlElement>();
        final visibility = values.any((e) => e.name.local == 'attrName' && e.innerText == 'style.visibility');
        final hidden = values.any((e) => e.name.local == 'strVal' && e.getAttribute('val') == 'hidden');
        final kind = switch (actionType) {
          'set' when visibility => hidden ? EffectKind.disappear : EffectKind.appear,
          'animEffect' when action.getAttribute('filter') == 'fade' =>
            action.getAttribute('transition') == 'out' ? EffectKind.disappear : EffectKind.fade,
          'animMotion' => EffectKind.move,
          _ when preset == 'entr' && presetId == '1' => EffectKind.appear,
          _ when preset == 'exit' && presetId == '1' => EffectKind.disappear,
          _ => null,
        };
        if (kind != null) {
          yield PageEffect(objectId: id, kind: kind, automatic: type != 'clickEffect');
          // One supported appearance per object in this PowerPoint effect node.
          break;
        }
      }
    }
  }

}
String normalizePart(String parent,String target) {
  final parts=<String>[];
  for(final part in (target.startsWith('/')?target.substring(1):'$parent/$target').split('/')){
    if(part=='..'){if(parts.isEmpty)throw const FormatException('잘못된 ZIP 경로');parts.removeLast();}
    else if(part.isNotEmpty&&part!='.')parts.add(part);
  }return parts.join('/');
}
Archive safeZip(Uint8List bytes) {
  if(bytes.length>256*1024*1024)throw const FormatException('ZIP 크기 제한 256MB');
  final archive=ZipDecoder().decodeBytes(bytes,verify:true);var size=0;
  if(archive.files.length>4000)throw const FormatException('ZIP 항목 수 제한');
  for(final f in archive.files){if(f.name.startsWith('/')||f.name.split('/').contains('..')||f.name.contains('\\'))throw const FormatException('잘못된 ZIP 경로');
    size+=f.size;if(size>512*1024*1024)throw const FormatException('압축 해제 크기 제한 512MB');}
  return archive;
}
