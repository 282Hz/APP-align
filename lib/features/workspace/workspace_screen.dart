import 'dart:async';
import 'dart:ui' show AppExitResponse;
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../app/theme.dart';
import '../../models/workspace.dart';
import '../../services/pdf_service.dart';
import '../../services/ocr_service.dart';
import '../../services/transfer_service.dart';
import '../../services/workspace_controller.dart';
import '../../widgets/panels.dart';
import '../document/b_panel.dart';
import '../document/document_view.dart';
import '../mindmap/mindmap_view.dart';
import '../presentation/presentation_view.dart';
import 'figure_layer.dart';

class WorkspaceScreen extends StatefulWidget {
  final WorkspaceController controller;final PdfService? pdf;
  const WorkspaceScreen({super.key,required this.controller,this.pdf});
  @override State<WorkspaceScreen> createState()=>_WorkspaceScreenState();
}
class _WorkspaceScreenState extends State<WorkspaceScreen> with WidgetsBindingObserver {
  WorkspaceController get c=>widget.controller;
  TransferService? get transfer=>widget.pdf==null?null:TransferService(c,widget.pdf!);
  bool expanded=false,chrome=true,presenting=false,busy=false,searching=false;
  String query='',busyLabel='';
  final searchInput=TextEditingController();
  Timer? writing;
  bool isWriting=false;
  List<({WorkspaceNode node,NotePage? page,String text,Rect? rect})> results=[];
  int searchGeneration=0;
  @override void initState(){super.initState();WidgetsBinding.instance.addObserver(this);c.session['laser']=false;}
  @override void dispose(){WidgetsBinding.instance.removeObserver(this);searchInput.dispose();writing?.cancel();super.dispose();}
  @override void didChangeAppLifecycleState(AppLifecycleState state){if(state!=AppLifecycleState.resumed)c.flush();}
  @override Future<AppExitResponse> didRequestAppExit() async {await c.flush();return AppExitResponse.exit;}
  @override void didHaveMemoryPressure(){widget.pdf?.trim();PaintingBinding.instance.imageCache.clear();}
  void onScroll(double delta){if(c.settings['autoHide']==false||isWriting)return;if(delta.abs()<3)return;
    final show=delta<0;if(chrome!=show)setState(()=>chrome=show);}
  void onWriting(){writing?.cancel();isWriting=true;writing=Timer(const Duration(milliseconds:800),()=>isWriting=false);}
  Future<void> run(String label,Future<void> Function() action) async {
    setState((){busy=true;busyLabel=label;});
    try{await action();}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$label 실패: $e'),duration:const Duration(seconds:6)));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  @override Widget build(BuildContext context)=>ListenableBuilder(listenable:c,builder:(context,_)=>Scaffold(
    body:SafeArea(child:Column(children:[
      if(!presenting)_header(),
      if(!presenting&&c.inDocuments)_tabs(),
      if(c.saveError!=null)MaterialBanner(content:Text(c.saveError!),actions:[TextButton(onPressed:c.flush,child:const Text('다시 저장'))]),
      Expanded(child:LayoutBuilder(builder:(context,box){
        final width=box.maxWidth,narrow=width<600;
        final bLevel=c.session['bLevel'] as int? ?? 0;
        final bWidth=bLevel==0?80.0:bLevel==1?math.min(width*.42,280.0):math.min(width*.78,620.0);
        final toolSize=(c.settings['toolSize'] as num?)?.toDouble()??48;
        final bEnabled=c.bVisible&&!searching&&!presenting&&!(c.session['documents']==true&&c.active==null);
        return Stack(children:[
          Positioned.fill(child:presenting&&c.active!=null?PresentationView(controller:c,pdf:widget.pdf,onExit:(){c.state('laser',false);setState(()=>presenting=false);}):
            searching?_searchResults():c.inDocuments?_documents():c.session['documents']==true?_emptyDocumentView():MindmapView(controller:c)),
          if(bEnabled)Positioned(top:12,bottom:110,left:c.leftHand?null:12,right:c.leftHand?12:null,width:bWidth,
            child:BPanel(controller:c,pdf:widget.pdf,onImport:()=>_import(insert:true),onExtract:(pages)=>_extract(pages))),
          if(!c.bVisible&&!presenting&&!searching)Positioned(left:c.leftHand?null:0,right:c.leftHand?0:null,top:20,
            child:ToolButton(label:'B창',icon:Icons.view_sidebar_outlined,onTap:()=>c.state('bVisible',true))),
          if(c.inDocuments&&!presenting&&!searching)AnimatedPositioned(duration:motion,curve:Curves.easeOutCubic,
            right:c.leftHand?null:(chrome?12:-70),left:c.leftHand?(chrome?12:-70):null,top:12,bottom:100,
            width:toolSize+8,child:_toolbar()),
          if(c.inDocuments&&!presenting&&!searching)AnimatedPositioned(duration:motion,left:narrow?8:100,right:90,
            bottom:chrome?12:-90,height:toolSize+8,child:_specialTabs()),
          if(!presenting&&!searching)Positioned(bottom:12,left:c.leftHand?12:null,right:c.leftHand?null:12,child:_addButton()),
          if(!chrome&&!presenting)Positioned(left:0,right:0,bottom:0,height:20,child:GestureDetector(behavior:HitTestBehavior.translucent,onVerticalDragUpdate:(_)=>setState(()=>chrome=true),onTap:()=>setState(()=>chrome=true))),
          if(!chrome&&!presenting)Positioned(left:c.leftHand?0:null,right:c.leftHand?null:0,top:0,bottom:60,width:16,child:GestureDetector(behavior:HitTestBehavior.translucent,onHorizontalDragUpdate:(_)=>setState(()=>chrome=true))),
          if(!presenting)Positioned.fill(child:FigureLayer(controller:c,pdf:widget.pdf)),
          if(busy)Positioned.fill(child:ColoredBox(color:Colors.black26,child:Center(child:Card(child:Padding(padding:const EdgeInsets.all(24),child:Column(mainAxisSize:MainAxisSize.min,children:[const CircularProgressIndicator(),const SizedBox(height:16),Text(busyLabel)])))))),
        ]);
      }))
    ]))));
  Widget _header()=>Material(color:Theme.of(context).colorScheme.surface,child:SizedBox(height:58,child:Row(children:[
    IconButton(tooltip:'메뉴',onPressed:_menu,icon:const Icon(Icons.menu)),
    if(!searching)Padding(padding:const EdgeInsets.only(right:4),child:GestureDetector(onLongPress:()=>_handedness(),child:Container(padding:const EdgeInsets.all(3),
      decoration:BoxDecoration(color:Theme.of(context).scaffoldBackgroundColor,borderRadius:BorderRadius.circular(16)),
      child:Row(mainAxisSize:MainAxisSize.min,children:[for(final showDocs in [false,true])InkWell(borderRadius:BorderRadius.circular(12),
        onTap:(){c.state('documents',showDocs);},child:AnimatedContainer(duration:motion,padding:const EdgeInsets.symmetric(horizontal:10,vertical:9),
          decoration:BoxDecoration(color:(c.session['documents']==true)==showDocs?photoYellow:Colors.transparent,borderRadius:BorderRadius.circular(12)),
          child:Text(showDocs?'문서':'폴더',style:TextStyle(fontSize:12,color:(c.session['documents']==true)==showDocs?graphite:null))))])))),
    Expanded(child:searching?TextField(controller:searchInput,autofocus:true,decoration:const InputDecoration(hintText:'검색',isDense:true),onChanged:_search):_breadcrumb()),
    IconButton(tooltip:searching?'검색 종료':'검색',onPressed:(){setState(()=>searching=!searching);if(!searching){searchGeneration++;query='';searchInput.clear();}},icon:Icon(searching?Icons.close:Icons.search)),
    IconButton(tooltip:'공유',onPressed:_export,icon:const Icon(Icons.ios_share)),
  ])));
  Widget _breadcrumb(){
    final folders=<WorkspaceNode>[];var id=c.inDocuments?c.data.nodes.where((n)=>n.documentId==c.activeId).firstOrNull?.parentId:c.folderId;final seen=<String>{};while(id!=null&&seen.add(id)){final n=c.node(id);if(n==null)break;folders.insert(0,n);id=n.parentId;}
    return SingleChildScrollView(scrollDirection:Axis.horizontal,reverse:true,child:Row(children:[
      InkWell(onTap:()=>c.focusFolder(null),child:const Padding(padding:EdgeInsets.symmetric(vertical:14,horizontal:4),child:Text('전체',style:TextStyle(fontSize:12)))),
      for(final folder in folders)...[const Icon(Icons.chevron_right,size:14),InkWell(onTap:()=>c.focusFolder(folder.id),child:Text(folder.name,style:const TextStyle(fontSize:12)))],
      if(c.inDocuments)...[const Icon(Icons.chevron_right,size:14),InkWell(onTap:()async{
        final doc=c.active!,name=await askText(context,'이름 변경',value:doc.title);if(name!=null){final n=c.data.nodes.where((n)=>n.documentId==doc.id).firstOrNull;if(n!=null)c.renameNode(n,name);}},
        child:Text(c.active!.title,style:const TextStyle(fontSize:12,fontWeight:FontWeight.w600)))],
    ]));
  }
  Widget _tabs()=>SizedBox(height:42,child:ListView(scrollDirection:Axis.horizontal,children:[for(final id in c.tabs)
    LongPressDraggable<String>(delay:Duration(milliseconds:Theme.of(context).platform==TargetPlatform.windows?0:500),data:id,feedback:Material(color:photoYellow,borderRadius:BorderRadius.circular(10),child:Padding(padding:const EdgeInsets.all(14),child:Text(c.data.documents[id]!.title))),
      child:InkWell(onTap:()=>c.openDocument(id),child:Container(constraints:const BoxConstraints(minWidth:140,maxWidth:240),padding:const EdgeInsets.only(left:14,right:2),
        decoration:BoxDecoration(color:c.activeId==id?Theme.of(context).colorScheme.surface:null,border:Border(bottom:BorderSide(color:c.activeId==id?photoYellow:Colors.transparent,width:3))),
        child:Row(mainAxisSize:MainAxisSize.min,children:[Flexible(child:Text(c.data.documents[id]!.title,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:12))),
          IconButton(tooltip:'탭 닫기',onPressed:()=>c.closeDocument(id),icon:const Icon(Icons.close,size:15))]))))]));
  Widget _documents(){
    final split=c.session['split'] as String?;
    final storedPair=List<String>.from(c.session['splitPair']??[]);
    final hasSplit=storedPair.length==2&&storedPair.every(c.data.documents.containsKey);
    Widget pane(String id)=>DocumentView(key:ValueKey(id),controller:c,pdf:widget.pdf,documentId:id,onScroll:onScroll,onWriting:onWriting);
    return LayoutBuilder(builder:(context,box)=>DragTarget<String>(onWillAcceptWithDetails:(d)=>d.data!=c.activeId,onAcceptWithDetails:(d){
      final local=(context.findRenderObject() as RenderBox?)?.globalToLocal(d.offset)??Offset.zero;
      c.session['splitVertical']=local.dy<box.maxHeight*.22||local.dy>box.maxHeight*.78;
      c.session['split']=d.data;c.session['splitPair']=[c.activeId!,d.data];c.changed();
    },builder:(context,candidates,rejected){
      if(!hasSplit)return Stack(children:[Positioned.fill(child:pane(c.activeId!)),if(candidates.isNotEmpty)Positioned.fill(child:IgnorePointer(child:DecoratedBox(decoration:BoxDecoration(border:Border.all(color:photoYellow,width:8)))))]);
      final vertical=c.session['splitVertical']==true,ratio=(c.session['splitRatio'] as num?)?.toDouble()?? .5;
      // Keep the two visible documents stable when the pen activates either side.
      final pair=List<String>.from(c.session['splitPair']??[c.activeId!,split!]);
      if(!pair.contains(c.activeId)){pair[0]=c.activeId!;c.session['splitPair']=pair;}
      final primary=pair[0],secondary=pair[1];
      final divider=GestureDetector(onDoubleTap:(){c.session.remove('split');c.session.remove('splitPair');c.changed();},
        onPanUpdate:(d)=>c.state('splitRatio',(ratio+(vertical?d.delta.dy/box.maxHeight:d.delta.dx/box.maxWidth)).clamp(.2,.8)),
        child:MouseRegion(cursor:vertical?SystemMouseCursors.resizeRow:SystemMouseCursors.resizeColumn,child:Container(width:vertical?null:8,height:vertical?8:null,color:opticalBlue.withValues(alpha:.45))));
      return Flex(direction:vertical?Axis.vertical:Axis.horizontal,children:[Expanded(flex:(ratio*1000).round(),child:pane(primary)),divider,Expanded(flex:((1-ratio)*1000).round(),child:pane(secondary))]);
    }));
  }
  Widget _toolbar()=>Material(color:Theme.of(context).colorScheme.surface,borderRadius:BorderRadius.circular(18),elevation:1,child:SingleChildScrollView(child:Padding(padding:const EdgeInsets.all(4),child:Column(children:[
    ToolButton(label:'이동',icon:Icons.pan_tool_outlined,selected:c.tool==InkTool.hand,onTap:()=>c.setTool(InkTool.hand)),
    ToolButton(label:'펜',icon:_penIcon(c.tool),selected:[InkTool.pen,InkTool.fountain,InkTool.pencil,InkTool.brush,InkTool.crayon].contains(c.tool),onTap:()=>c.setTool(InkTool.pen),onLongPress:_pens),
    ToolButton(label:'형광펜 · 밑줄',icon:Icons.border_color,selected:c.tool==InkTool.highlighter||c.tool==InkTool.underline,onTap:()=>c.setTool(InkTool.highlighter),onLongPress:_highlighter),
    ToolButton(label:'지우개',icon:Icons.auto_fix_normal,selected:c.tool==InkTool.eraser,onTap:()=>c.setTool(InkTool.eraser),onLongPress:()=>panel<void>(context,'지우개',(ctx)=>Column(children:[for(final whole in [false,true])ListTile(title:Text(whole?'획 전체':'부분 지우기'),selected:(c.settings['wholeEraser']==true)==whole,onTap:(){c.setting('wholeEraser',whole);Navigator.pop(ctx);})]))),
    ToolButton(label:'선택',icon:Icons.gesture,selected:c.tool==InkTool.lasso||c.tool==InkTool.rectangleSelect,onTap:()=>c.setTool(InkTool.lasso),onLongPress:()=>panel<void>(context,'선택',(ctx)=>Column(children:[for(final tool in [InkTool.lasso,InkTool.rectangleSelect])ListTile(title:Text(toolNames[tool.index]),onTap:(){c.setTool(tool);Navigator.pop(ctx);})]))),
    ToolButton(label:'도형',icon:Icons.category_outlined,selected:c.tool==InkTool.shape,onTap:()=>c.setTool(InkTool.shape),onLongPress:_shapes),
    ToolButton(label:'글자',icon:Icons.text_fields,selected:c.tool==InkTool.text,onTap:()=>c.setTool(InkTool.text)),
    ToolButton(label:'Figure 영역',icon:Icons.crop_free,selected:c.tool==InkTool.figure,onTap:()=>c.setTool(InkTool.figure)),
    SizedBox(width:ToolSizing.of(context),height:ToolSizing.of(context),child:IconButton(tooltip:'색상',onPressed:()async{final v=await colorPanel(context,c);if(v!=null)c.setting('color',v);},icon:Container(width:23,height:23,decoration:BoxDecoration(color:Color(c.color),shape:BoxShape.circle,border:Border.all(color:Colors.black26))))),
    ToolButton(label:'굵기',icon:Icons.line_weight,onTap:_width),
    ToolButton(label:'글씨 보정',icon:Icons.auto_awesome,selected:c.settings['smooth']!=false,onTap:()=>c.setting('smooth',c.settings['smooth']==false)),
    ToolButton(label:'갈고리 제거',icon:Icons.rounded_corner,selected:c.settings['dehook']!=false,onTap:()=>c.setting('dehook',c.settings['dehook']==false)),
    ToolButton(label:'자 · 각도기',icon:Icons.straighten,selected:c.guides,onTap:()=>c.setting('guides',!c.guides)),
    ToolButton(label:'실행 취소',icon:Icons.undo,onTap:c.canUndo?c.undo:null),
    ToolButton(label:'다시 실행',icon:Icons.redo,onTap:c.canRedo?c.redo:null),
  ]))));
  IconData _penIcon(InkTool tool)=>switch(tool){InkTool.brush=>Icons.brush,InkTool.pencil=>Icons.edit,InkTool.crayon=>Icons.draw,InkTool.fountain=>Icons.edit_note,_=>Icons.edit_outlined};
  Widget _specialTabs()=>Material(color:Theme.of(context).colorScheme.surface,borderRadius:BorderRadius.circular(18),elevation:1,child:SingleChildScrollView(scrollDirection:Axis.horizontal,child:Padding(padding:const EdgeInsets.all(4),child:Row(children:[
    ToolButton(label:'발표',icon:Icons.slideshow,onTap:()=>setState(()=>presenting=true)),
    ToolButton(label:'책갈피',icon:c.page!.bookmark==null?Icons.bookmark_outline:Icons.bookmark,selected:c.page!.bookmark!=null,
      onTap:()=>c.mutatePage((p)=>p.bookmark=p.bookmark==null?'페이지 ${c.pageIndex()+1}':null),onLongPress:()async{final name=await askText(context,'책갈피',value:c.page!.bookmark??'페이지 ${c.pageIndex()+1}');if(name!=null)c.mutatePage((p)=>p.bookmark=name);}),
    ToolButton(label:'잠금',icon:c.locked?Icons.lock:Icons.lock_open,selected:c.locked,onTap:()=>c.state('locked',!c.locked)),
    ToolButton(label:'필기 숨김',icon:Icons.draw_outlined,selected:c.hideInk,onTap:()=>c.state('hideInk',!c.hideInk)),
    ToolButton(label:'배경 숨김',icon:Icons.grid_off,selected:c.hideBackground,onTap:()=>c.state('hideBackground',!c.hideBackground)),
    ToolButton(label:'레이저',icon:Icons.gesture,selected:c.laser,onTap:()=>c.state('laser',!c.laser),onLongPress:()=>laserSettings(context,c)),
    ToolButton(label:'현재 도구 즐겨찾기',icon:Icons.star_outline,onTap:(){c.rememberTool();c.favorite(ToolPreset(c.tool,c.color,c.width));}),
    for(final p in [...c.presets.where((p)=>p.favorite),...c.presets.where((p)=>!p.favorite)])ToolButton(label:'${toolNames[p.tool.index]} ${p.width}',icon:p.favorite?Icons.star:_penIcon(p.tool),
      selected:c.tool==p.tool&&c.color==p.color&&c.width==p.width,onTap:()=>c.usePreset(p),onLongPress:()=>c.favorite(p)),
  ]))));
  Widget _addButton(){
    final buttons=<Widget>[
      if(expanded&&!c.inDocuments)...[
        Padding(padding:const EdgeInsets.symmetric(horizontal:5),child:_circle('파일',Icons.note_add_outlined,(){setState(()=>expanded=false);_newDocument();})),
        Padding(padding:const EdgeInsets.symmetric(horizontal:5),child:_circle('폴더',Icons.create_new_folder_outlined,(){setState(()=>expanded=false);folderEditor(context,c);})),
      ],
      Padding(padding:const EdgeInsets.only(left:5),child:_circle('추가',expanded&&!c.inDocuments?Icons.close:Icons.add,(){
        if(c.inDocuments){c.addPage();}else if(c.session['documents']==true){_newDocument();}else{setState(()=>expanded=!expanded);}})),
    ];
    return TapRegion(onTapOutside:(_){if(expanded)setState(()=>expanded=false);},child:AnimatedSize(duration:motion,curve:Curves.easeOutCubic,
      child:Row(mainAxisSize:MainAxisSize.min,children:c.leftHand?buttons.reversed.toList():buttons)));
  }
  Widget _circle(String label,IconData icon,VoidCallback tap)=>Semantics(label:label,button:true,child:Material(color:photoYellow,shape:const CircleBorder(),child:InkWell(customBorder:const CircleBorder(),onTap:tap,child:SizedBox(width:64,height:64,child:Icon(icon,color:graphite,size:26)))));
  Widget _emptyDocumentView()=>Center(child:Row(mainAxisSize:MainAxisSize.min,children:[
    TextButton(onPressed:()=>c.state('documents',false),child:const Text('폴더')),
    const SizedBox(width:12),FilledButton(onPressed:_newDocument,child:const Text('새 노트'))]));
  Future<void> _newDocument() async {
    final input=TextEditingController();var paper=c.settings['defaultPaper'] as String? ?? 'A4',landscape=false;
    await panel<void>(context,'파일 만들기',(ctx)=>StatefulBuilder(builder:(context,set)=>Column(children:[
      TextField(controller:input,autofocus:true,decoration:const InputDecoration(labelText:'파일 이름')),
      const SizedBox(height:12),Row(children:[Expanded(child:DropdownButtonFormField<String>(initialValue:paper,items:[for(final p in ['A4','A5','16:9'])DropdownMenuItem(value:p,child:Text(p))],onChanged:(v)=>set((){paper=v!;landscape=paper=='16:9';}))),
        const SizedBox(width:16),IconButton(tooltip:landscape?'가로':'세로',onPressed:()=>set(()=>landscape=!landscape),icon:Icon(landscape?Icons.crop_landscape:Icons.crop_portrait))]),
      const SizedBox(height:20),Align(alignment:Alignment.centerRight,child:FilledButton(onPressed:(){
        var size=switch(paper){'A5'=>const Size(419.53,595.28),'16:9'=>const Size(960,540),_=>const Size(595.28,841.89)};
        if(landscape&&size.width<size.height||!landscape&&size.width>size.height&&paper!='16:9')size=Size(size.height,size.width);
        c.addDocument(input.text.trim().isEmpty?'새 노트':input.text.trim(),width:size.width,height:size.height);Navigator.pop(ctx);
      },child:const Text('만들기')))])));
    Future<void>.delayed(const Duration(milliseconds:400),input.dispose);
  }
  void _handedness()=>panel<void>(context,'조작 방향',(ctx)=>ListTile(title:Text(c.leftHand?'오른손잡이용으로 바꾸기':'왼손잡이용으로 바꾸기'),onTap:(){c.setting('leftHand',!c.leftHand);Navigator.pop(ctx);}));
  void _pens()=>panel<void>(context,'펜',(ctx)=>Wrap(spacing:8,children:[for(final p in [InkTool.pen,InkTool.fountain,InkTool.pencil,InkTool.brush,InkTool.crayon])TextButton.icon(onPressed:(){c.setTool(p);Navigator.pop(ctx);},icon:Icon(_penIcon(p)),label:Text(toolNames[p.index]))]));
  void _highlighter()=>panel<void>(context,'형광펜 · 밑줄',(ctx)=>Column(children:[
    Row(mainAxisAlignment:MainAxisAlignment.spaceEvenly,children:[for(final tool in [InkTool.highlighter,InkTool.underline])TextButton(onPressed:()=>c.setTool(tool),child:Text(toolNames[tool.index]))]),
    Row(mainAxisAlignment:MainAxisAlignment.spaceEvenly,children:[for(final fill in {'full':'전체','middle':'중간','bottom':'아래쪽'}.entries)TextButton(onPressed:()=>c.setting('highlightFill',fill.key),child:Text(fill.value))]),
    for(final mode in {'free':'자유형','straight':'직선 보정','text':'텍스트 맞춤'}.entries)ListTile(title:Text(mode.value),onTap:(){c.setting('highlightMode',mode.key);Navigator.pop(ctx);})]));
  void _shapes()=>panel<void>(context,'도형',(ctx)=>Wrap(spacing:8,runSpacing:8,children:[for(final s in {'line':'직선','arrow':'화살표','rectangle':'사각형','circle':'원','triangle':'삼각형','star':'별','polygon':'다각형','hexagon':'육각형'}.entries)TextButton(onPressed:(){c.setting('shape',s.key);c.setTool(InkTool.shape);Navigator.pop(ctx);},child:Text(s.value))]));
  void _width(){var value=c.width;panel<void>(context,'굵기',(ctx)=>StatefulBuilder(builder:(context,set)=>Column(children:[
    Slider(value:value.clamp(.5,30),min:.5,max:30,label:value.toStringAsFixed(1),onChanged:(v)=>set(()=>value=v)),
    FilledButton(onPressed:(){c.setting('width',value);Navigator.pop(ctx);},child:const Text('적용'))])));}
  void _menu()=>panel<void>(context,'Align Notes',(ctx)=>Column(children:[
    ListTile(leading:const Icon(Icons.file_open_outlined),title:const Text('가져오기'),onTap:(){Navigator.pop(ctx);_import();}),
    if(c.inDocuments)ListTile(leading:const Icon(Icons.document_scanner_outlined),title:const Text('글자 인식'),onTap:(){Navigator.pop(ctx);_recognizePage();}),
    if(c.inDocuments)ListTile(leading:const Icon(Icons.description_outlined),title:const Text('페이지 설정'),onTap:(){Navigator.pop(ctx);_pageSettings();}),
    ListTile(leading:const Icon(Icons.settings_outlined),title:const Text('설정'),onTap:(){Navigator.pop(ctx);_settings();}),
    ListTile(leading:const Icon(Icons.save_outlined),title:const Text('지금 저장'),onTap:(){c.flush();Navigator.pop(ctx);}),
    if(!c.inDocuments)ListTile(leading:const Icon(Icons.undo),title:const Text('배치 실행 취소'),onTap:(){c.undoMap();Navigator.pop(ctx);}),
  ]));
  void _settings()=>panel<void>(context,'설정',(ctx)=>StatefulBuilder(builder:(context,set)=>Column(children:[
    for(final entry in {'dark':'다크 모드','night':'문서 야간 보기','leftHand':'왼손잡이','autoHide':'자동 숨김','smooth':'글씨 보정','dehook':'갈고리 제거','palmRejection':'손바닥 방지'}.entries)
      SwitchListTile(title:Text(entry.value),value:entry.key=='autoHide'||entry.key=='smooth'||entry.key=='dehook'||entry.key=='palmRejection'?c.settings[entry.key]!=false:c.settings[entry.key]==true,
        onChanged:(v){c.setting(entry.key,v);set((){});}),
    ListTile(title:const Text('도구 크기'),trailing:DropdownButton<double>(value:(c.settings['toolSize'] as num?)?.toDouble()??48,items:const [DropdownMenuItem(value:48,child:Text('기본')),DropdownMenuItem(value:56,child:Text('크게')),DropdownMenuItem(value:64,child:Text('더 크게'))],onChanged:(v){c.setting('toolSize',v);set((){});})),
    ListTile(title:const Text('B창 크기'),trailing:DropdownButton<int>(value:c.session['bLevel']??0,items:const [DropdownMenuItem(value:0,child:Text('작은')),DropdownMenuItem(value:1,child:Text('큰')),DropdownMenuItem(value:2,child:Text('대왕'))],onChanged:(v){c.state('bLevel',v);set((){});})),
    ListTile(title:const Text('기본 용지'),trailing:DropdownButton<String>(value:c.settings['defaultPaper']??'A4',items:[for(final p in ['A4','A5','16:9'])DropdownMenuItem(value:p,child:Text(p))],onChanged:(v){c.setting('defaultPaper',v);set((){});})),
    ListTile(title:const Text('기본 글꼴'),subtitle:Text(c.settings['fontFamily']??'시스템'),onTap:()async{final value=await askText(context,'기본 글꼴',value:c.settings['fontFamily']??'',label:'설치된 글꼴 이름');if(value!=null){c.setting('fontFamily',value);set((){});}}),
    ListTile(title:const Text('저장 · 복원'),subtitle:const Text('로컬 자동 저장 · 이중 복구본'),trailing:const Icon(Icons.check_circle_outline),onTap:c.flush),
    ListTile(title:const Text('내보내기 기본값'),trailing:DropdownButton<String>(value:c.settings['exportDefault']??'pdf',items:[for(final p in ['pdf','pptx','png','align'])DropdownMenuItem(value:p,child:Text(p.toUpperCase()))],onChanged:(v){c.setting('exportDefault',v);set((){});})),
    const ListTile(title:Text('계정 · 동기화'),subtitle:Text('로컬 저장 사용 중. 계정 · 기기 동기화는 아직 지원하지 않습니다.')),
  ])));
  Future<void> _import({bool insert=false}) async {
    if(transfer==null)return;
    final files=await transfer!.pickFiles();
    for(final file in files){
      if(file.name.toLowerCase().endsWith('.pdf')){
        List<NotePage>? all;await run('PDF 읽기',()async{all=await widget.pdf!.importPdf(file.bytes);});if(all==null||!mounted)continue;
        final selected=await _selectImportPages(all!);if(selected==null||selected.isEmpty||!mounted)continue;
        if(insert&&c.active!=null){if(c.locked)return;c.checkpoint();c.active!.pages.insertAll(c.pageIndex()+1,selected);c.changed();}
        else c.addDocument(file.name,pages:selected);
      }else await run('가져오기',()async{final doc=await transfer!.import(file.name,file.bytes,insert:insert);if(mounted&&doc?.metadata['importNotice'] is String)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(doc!.metadata['importNotice'])));});
    }
  }
  Future<List<NotePage>?> _selectImportPages(List<NotePage> pages) async {
    final selected=pages.map((p)=>p.id).toSet();
    return panel<List<NotePage>>(context,'PDF 페이지',(ctx)=>StatefulBuilder(builder:(context,set)=>Column(children:[
      Row(children:[TextButton(onPressed:()=>set((){if(selected.length==pages.length)selected.clear();else selected.addAll(pages.map((p)=>p.id));}),child:const Text('전체 선택')),
        const Spacer(),FilledButton(onPressed:()=>Navigator.pop(ctx,pages.where((p)=>selected.contains(p.id)).toList()),child:Text('${selected.length}쪽 가져오기'))]),
      SizedBox(height:MediaQuery.sizeOf(context).height*.55,child:GridView.builder(gridDelegate:const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent:150,childAspectRatio:.65,crossAxisSpacing:12,mainAxisSpacing:12),itemCount:pages.length,itemBuilder:(context,i){
        final p=pages[i];return InkWell(onTap:()=>set((){if(!selected.add(p.id))selected.remove(p.id);}),child:Container(padding:const EdgeInsets.all(6),
          decoration:BoxDecoration(border:Border.all(color:selected.contains(p.id)?photoYellow:Colors.black12,width:2),borderRadius:BorderRadius.circular(8)),
          child:Column(children:[Expanded(child:FutureBuilder(future:widget.pdf!.render(p,width:180),builder:(context,snapshot)=>snapshot.data==null?const SizedBox.shrink():Image.memory(snapshot.data!))),Text('${i+1}')])));}))
    ])));
  }
  void _extract(List<NotePage> pages){c.addDocument('${c.active!.title} · 추출',pages:pages);}
  Future<void> _export()async{
    await panel<void>(context,'공유 · 내보내기',(ctx)=>Column(children:[
      if(c.active!=null)for(final format in ['PDF','PPTX','PNG','JPG'])ListTile(title:Text(format),onTap:(){Navigator.pop(ctx);_exportFormat(format);}),
      ListTile(title:const Text('Align 원본 · 전체 공간'),onTap:(){Navigator.pop(ctx);_exportFormat('ALIGN');})]));
  }
  void _exportFormat(String format){if(transfer==null)return;run('$format 내보내기',()async{
    final service=transfer!,doc=c.active;
    if(format=='ALIGN'){await service.saveAs('Align Notes.align',await service.exportWorkspace());return;}
    if(doc==null)return;
    final title=doc.title.replaceFirst(RegExp(r'\.[a-zA-Z0-9]+$'),'');
    switch(format){
      case 'PDF':await service.saveAs('$title.pdf',await service.exportPdf(doc));
      case 'PPTX':await service.saveAs('$title.pptx',await service.exportPptx(doc));
      case 'PNG':case 'JPG':
        if(doc.pages.length==1&&format=='PNG'){await service.saveAs('$title.png',await service.renderPage(doc.pages.first));}
        else{await service.saveAs('$title-${format.toLowerCase()}.zip',await service.exportImages(doc,jpeg:format=='JPG'));}
    }
  });}
  Future<void> _search(String value)async{
    query=value;final generation=++searchGeneration;
    if(value.trim().isEmpty){setState(()=>results=[]);return;}
    final q=value.toLowerCase(),found=<({WorkspaceNode node,NotePage? page,String text,Rect? rect})>[];
    final scope=c.session['searchAll']!=false?c.data.nodes:[...c.children(c.folderId),if(c.folderId!=null)...c.descendants(c.folderId!)];
    for(final n in scope.toSet()){
      if(generation!=searchGeneration)return;
      if(n.name.toLowerCase().contains(q)||n.tags.any((t)=>t.toLowerCase().contains(q)))found.add((node:n,page:null,text:n.name,rect:null));
      final doc=c.data.documents[n.documentId];if(doc==null)continue;
      for(final p in doc.pages){
        if(generation!=searchGeneration)return;
        final texts=<({String text,Rect? rect})>[(text:p.recognizedText,rect:null),if(p.bookmark!=null)(text:p.bookmark!,rect:null),...p.objects.map((o)=>(text:o.text,rect:o.rect))];
        if(widget.pdf!=null&&p.source!=null){try{texts.addAll((await widget.pdf!.text(p)).map((t)=>(text:t.text,rect:t.rect)));}catch(_){}}
        final match=texts.where((t)=>t.text.toLowerCase().contains(q)).firstOrNull;
        if(match!=null)found.add((node:n,page:p,text:match.text,rect:match.rect));if(found.length>=200)break;
      }if(found.length>=200)break;
    }
    if(mounted&&generation==searchGeneration)setState(()=>results=found);
  }
  Widget _searchResults()=>Column(children:[Row(children:[
    TextButton(onPressed:(){c.state('searchAll',false);_search(query);},child:const Text('현재 폴더')),
    TextButton(onPressed:(){c.state('searchAll',true);_search(query);},child:const Text('전체'))]),
    Expanded(child:ListView.builder(itemCount:results.length,itemBuilder:(context,i){final result=results[i];return ListTile(
      leading:Icon(result.node.isFolder?Icons.folder_outlined:Icons.description_outlined),title:Text(result.node.name),subtitle:Text(result.text,maxLines:2,overflow:TextOverflow.ellipsis),
      onTap:(){setState(()=>searching=false);if(result.node.isFolder)c.focusFolder(result.node.id);else{c.openDocument(result.node.documentId!);if(result.page!=null){c.setPage(c.active!.pages.indexOf(result.page!));if(result.rect!=null)c.state('focusHit',{'nonce':DateTime.now().microsecondsSinceEpoch,'doc':c.activeId,'page':result.page!.id,'rect':[result.rect!.left,result.rect!.top,result.rect!.width,result.rect!.height]});}}});})),
  ]);
  void _pageSettings(){
    if(c.page==null)return;final current=c.page!;var background=current.background,layout=current.layout,all=false,landscape=current.width>current.height,fill=false;
    var paper='유지';int color=current.paperColor;
    panel<void>(context,'페이지 설정',(ctx)=>StatefulBuilder(builder:(context,set)=>Column(children:[
      Row(children:[Expanded(child:DropdownButtonFormField<BackgroundKind>(initialValue:background,decoration:const InputDecoration(labelText:'배경'),items:[for(final b in BackgroundKind.values)DropdownMenuItem(value:b,child:Text(backgroundNames[b.index]))],onChanged:(v)=>set(()=>background=v!))),
        const SizedBox(width:12),IconButton(tooltip:'배경색',icon:Icon(Icons.palette_outlined,color:Color(color)==Colors.white?null:Color(color)),onPressed:()async{final v=await colorPanel(context,c,initial:color);if(v!=null)set(()=>color=v);})]),
      const SizedBox(height:12),DropdownButtonFormField<TextLayout>(initialValue:layout,decoration:const InputDecoration(labelText:'텍스트 레이아웃'),items:[for(final l in TextLayout.values)DropdownMenuItem(value:l,child:Text(['자유 텍스트 상자','제목 + 본문','본문만','2단 본문'][l.index]))],onChanged:(v)=>set(()=>layout=v!)),
      const SizedBox(height:12),Row(children:[Expanded(child:DropdownButtonFormField<String>(initialValue:paper,decoration:const InputDecoration(labelText:'용지 크기'),items:[for(final p in ['유지','A4','A5','16:9'])DropdownMenuItem(value:p,child:Text(p))],onChanged:(v)=>set((){paper=v!;landscape=paper=='16:9';}))),
        IconButton(tooltip:'방향',onPressed:()=>set(()=>landscape=!landscape),icon:Icon(landscape?Icons.crop_landscape:Icons.crop_portrait))]),
      Row(children:[Expanded(child:RadioListTile<bool>(title:const Text('비율 유지'),value:false,groupValue:fill,onChanged:(v)=>set(()=>fill=v!))),Expanded(child:RadioListTile<bool>(title:const Text('채우기'),value:true,groupValue:fill,onChanged:(v)=>set(()=>fill=v!)))]),
      SwitchListTile(title:const Text('전체 페이지'),value:all,onChanged:(v)=>set(()=>all=v)),
      FilledButton(onPressed:(){if(c.locked)return;c.checkpoint();for(final p in all?c.active!.pages:[current]){
        p.background=background;p.paperColor=color;
        if(p.layout!=layout){p.layout=layout;_applyTextLayout(p);}
        if(paper!='유지'){
          var size=switch(paper){'A5'=>const Size(419.53,595.28),'16:9'=>const Size(960,540),_=>const Size(595.28,841.89)};
          if(landscape!=(size.width>size.height))size=Size(size.height,size.width);
          final sx=size.width/p.width,sy=size.height/p.height,s=fill?math.max(sx,sy):math.min(sx,sy),dx=(size.width-p.width*s)/2,dy=(size.height-p.height*s)/2;
          for(final stroke in p.strokes){stroke.width*=s;stroke.points=stroke.points.map((point)=>InkPoint(point.x*s+dx,point.y*s+dy,point.p,point.t,point.tilt)).toList();}
          for(final o in p.objects){o.x=o.x*s+dx;o.y=o.y*s+dy;o.width*=s;o.height*=s;o.fontSize*=s;}
          p.sourceScale*=s;p.sourceX=p.sourceX*s+dx;p.sourceY=p.sourceY*s+dy;p.width=size.width;p.height=size.height;
        }
      }c.changed();Navigator.pop(ctx);},child:const Text('적용'))
    ])));
  }
  void _recognizePage(){
    if(transfer==null||c.page==null)return;
    run('글자 인식',()async{
      final page=c.page!,bytes=await transfer!.renderPage(c.page!,maxWidth:1600),hash=await widget.pdf!.store.putBlob(bytes);
      final lines=await OcrService().recognize(widget.pdf!.store.blobPath(hash));
      page.recognizedText=lines.map((l)=>l.text).join('\n');c.changed();
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('${lines.length}줄 인식')));
    });
  }
  void _applyTextLayout(NotePage p){
    // Existing content is retained. New placeholders only contain empty text.
    final w=p.width,h=p.height;
    if(p.layout==TextLayout.titleBody){p.objects.add(PageObject(x:40,y:35,width:w-80,height:65,fontSize:28));p.objects.add(PageObject(x:40,y:120,width:w-80,height:h-170));}
    if(p.layout==TextLayout.body)p.objects.add(PageObject(x:40,y:40,width:w-80,height:h-80));
    if(p.layout==TextLayout.columns){for(var i=0;i<2;i++)p.objects.add(PageObject(x:40+i*(w-60)/2,y:40,width:(w-100)/2,height:h-80));}
  }
}
