import 'dart:async';
import 'dart:ui' show AppExitResponse;
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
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
import 'reference_window.dart';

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
  String? openPanel, referenceId;
  final controls = Object();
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
  void onScroll(double delta){if(c.settings['autoHide']==false||isWriting||openPanel!=null||expanded)return;if(delta.abs()<3)return;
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
        final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
        final side = landscape || c.settings['portraitSideTools'] == true;
        final toolSize = (c.settings['toolSize'] as num?)?.toDouble() ?? 48;
        final circleSize = box.maxHeight < 350 ? 44.0 : box.maxWidth < 500 ? 48.0 : 54.0;
        final editing = !presenting && !searching;
        final documents = editing && c.inDocuments;
        final visible = editing && chrome;
        final toolsVisible = visible && c.inDocuments;
        final dockHeight = toolSize + 34;
        final actionsY = side ? 8.0 : c.inDocuments ? dockHeight + 10 : circleSize + 14;
        final inset = side || !c.inDocuments ? circleSize + 16 : actionsY + circleSize + 5;
        final panel = openPanel;
        final management = panel == 'manage' || panel == 'script';
        final panelWidth = math.min(box.maxWidth - (side ? toolSize + 28 : 16), management ? 480.0 : 310.0);
        return Stack(children:[
          Positioned.fill(
            left: documents && side && c.leftHand ? toolSize + 8 : 0,
            right: documents && side && !c.leftHand ? toolSize + 8 : 0,
            bottom: documents ? inset : 0,
            child: presenting&&c.active!=null
                ? PresentationView(controller:c,pdf:widget.pdf,onExit:(){c.state('laser',false);setState(()=>presenting=false);})
                : searching ? _searchResults() : c.inDocuments ? _documents()
                : c.session['documents']==true ? _emptyDocumentView() : MindmapView(controller:c),
          ),
          if (toolsVisible) Positioned(
            left: side ? (c.leftHand ? 4 : null) : (c.leftHand ? circleSize + 14 : 4),
            right: side ? (c.leftHand ? null : 4) : (c.leftHand ? 4 : circleSize + 14),
            top: side ? 4 : null,
            bottom: side ? circleSize + 14 : 4,
            width: side ? toolSize : null,
            height: side ? null : dockHeight,
            child: TapRegion(groupId: controls, child: _toolbar(side, toolSize)),
          ),
          if (visible) Positioned(
            bottom: 8, left: c.leftHand ? 8 : null, right: c.leftHand ? null : 8,
            child: TapRegion(groupId: controls,
              child: _actionCircle(c.session['documents'] == true ? '문서' : '폴더', circleSize,
                filled: true, onLongPress: _handedness, onTap: () {
                  setState(() { expanded = false; openPanel = null; });
                  c.state('documents', c.session['documents'] != true);
                })),
          ),
          if (visible) Positioned(
            bottom: actionsY,
            left: c.leftHand ? (side ? circleSize + 14 : 8) : null,
            right: c.leftHand ? null : (side ? circleSize + 14 : 8),
            child: TapRegion(groupId: controls, child: _actionCircle('추가', circleSize,
              icon: expanded ? Icons.close : Icons.add,
              onTap: () => setState(() { expanded = !expanded; openPanel = null; }))),
          ),
          if (visible && (expanded || c.inDocuments)) Positioned(
            bottom: actionsY,
            left: c.leftHand ? circleSize * (side ? 2 : 1) + (side ? 20 : 14) : 6,
            right: c.leftHand ? 6 : circleSize * (side ? 2 : 1) + (side ? 20 : 14),
            height: circleSize,
            child: TapRegion(groupId: controls,
              onTapOutside: expanded ? (_) => setState(() => expanded = false) : null,
              child: _actionRow(circleSize)),
          ),
          if (visible && panel != null && (c.inDocuments || panel == 'manage'))
            Positioned(
              left: c.leftHand ? (side ? toolSize + 12 : 8) : null,
              right: c.leftHand ? null : (side ? toolSize + 12 : 8),
              bottom: side ? null : inset + 4,
              top: side ? 8 : null,
              width: panelWidth,
              child: TapRegion(
                groupId: controls,
                onTapOutside: (_) => setState(() => openPanel = null),
                child: management
                    ? SizedBox(
                      height: math.min(box.maxHeight - (side ? 20 : inset + 12), 450),
                      child: BPanel(key: ValueKey((panel, c.activeId)), controller: c,
                        pdf: widget.pdf, showScript: panel == 'script', onClose: _closePanel,
                        onImport: _insertPdf, onExtract: _extract))
                    : _toolPanel(panel, math.min(side ? box.maxHeight * .74 : 340, box.maxHeight - (side ? 20 : inset + 12))),
              ),
            ),
          if(!chrome&&!presenting)Positioned(left:0,right:0,bottom:0,height:16,child:GestureDetector(behavior:HitTestBehavior.translucent,onVerticalDragUpdate:(_)=>setState(()=>chrome=true),onTap:()=>setState(()=>chrome=true))),
          if(!presenting)Positioned.fill(child:FigureLayer(controller:c,pdf:widget.pdf)),
          if (c.data.documents.containsKey(referenceId))
            ReferenceWindow(key: ValueKey(referenceId), viewport: box.biggest,
              controller: c, pdf: widget.pdf, documentId: referenceId!,
              hidden: presenting, onClose: () => setState(() => referenceId = null)),
          if(busy)Positioned.fill(child:ColoredBox(color:Colors.black26,child:Center(child:Card(child:Padding(padding:const EdgeInsets.all(24),child:Column(mainAxisSize:MainAxisSize.min,children:[const CircularProgressIndicator(),const SizedBox(height:16),Text(busyLabel)])))))),
        ]);
      }))
    ]))));
  Widget _header()=>Material(color:Theme.of(context).colorScheme.surface,child:SizedBox(height:50,child:Row(children:[
    IconButton(tooltip:'메뉴',onPressed:_menu,icon:const Icon(Icons.menu)),
    Expanded(child:searching?TextField(controller:searchInput,autofocus:true,decoration:const InputDecoration(hintText:'검색',isDense:true),onChanged:_search):_breadcrumb()),
    IconButton(tooltip:searching?'검색 종료':'검색',onPressed:(){setState(()=>searching=!searching);if(!searching){searchGeneration++;query='';searchInput.clear();}},icon:Icon(searching?Icons.close:Icons.search)),
    IconButton(tooltip:'공유',onPressed:_export,icon:const Icon(Icons.ios_share)),
  ])));
  Widget _breadcrumb(){
    final folders=<WorkspaceNode>[];var id=c.inDocuments?c.data.nodes.where((n)=>n.documentId==c.activeId).firstOrNull?.parentId:c.folderId;final seen=<String>{};while(id!=null&&seen.add(id)){final n=c.node(id);if(n==null)break;folders.insert(0,n);id=n.parentId;}
    return Align(alignment: Alignment.centerLeft, child: SingleChildScrollView(scrollDirection:Axis.horizontal,reverse:true,child:Row(mainAxisSize: MainAxisSize.min,children:[
      InkWell(onTap:()=>c.focusFolder(null),child:const Padding(padding:EdgeInsets.symmetric(vertical:14,horizontal:4),child:Text('전체',style:TextStyle(fontSize:12)))),
      for(final folder in folders)...[const Icon(Icons.chevron_right,size:14),InkWell(onTap:()=>c.focusFolder(folder.id),child:Text(folder.name,style:const TextStyle(fontSize:12)))],
      if(c.inDocuments)...[const Icon(Icons.chevron_right,size:14),InkWell(onTap:()async{
        final doc=c.active!,name=await askText(context,'이름 변경',value:doc.title);if(name!=null){final n=c.data.nodes.where((n)=>n.documentId==doc.id).firstOrNull;if(n!=null)c.renameNode(n,name);}},
        child:Text(c.active!.title,style:const TextStyle(fontSize:12,fontWeight:FontWeight.w600)))],
    ])));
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
  void _closePanel() => setState(() => openPanel = null);

  void _togglePanel(String panel) => setState(() {
    expanded = false;
    openPanel = openPanel == panel ? null : panel;
  });

  void _selectTool(InkTool group) {
    if (c.toolGroup(c.tool) == group) {
      _togglePanel(group.name);
    } else {
      _closePanel();
      c.setTool(c.lastTool(group));
    }
  }

  Widget _toolbar(bool side, double size) {
    final entries = <(String, IconData, InkTool)>[
      ('이동', Icons.pan_tool_outlined, InkTool.hand),
      ('펜', _penIcon(c.tool), InkTool.pen),
      ('형광펜', Icons.border_color, InkTool.highlighter),
      ('지우개', Icons.auto_fix_normal, InkTool.eraser),
      ('도형', Icons.category_outlined, InkTool.shape),
      ('글자', Icons.text_fields, InkTool.text),
      ('선택', Icons.gesture, InkTool.lasso),
      if (side) ('Figure 영역', Icons.crop_free, InkTool.figure),
    ];
    final toolButtons = [
      for (final (label, icon, group) in entries)
        _miniButton(label, icon, size, () {
          if (group == InkTool.hand || group == InkTool.figure) {
            _closePanel();
            c.setTool(group);
          } else {
            _selectTool(group);
          }
        }, selected: c.toolGroup(c.tool) == group),
    ];
    final shortcuts = [
      _miniButton('관리', Icons.grid_view, side ? size : 72,
        () => _togglePanel('manage'), selected: openPanel == 'manage', inline: !side),
      _miniButton('대본', Icons.notes, side ? size : 72,
        () => _togglePanel('script'), selected: openPanel == 'script', inline: !side),
    ];
    final history = [
      _miniButton('실행 취소', Icons.undo, side ? size : 35, c.canUndo ? c.undo : null, inline: !side),
      _miniButton('다시 실행', Icons.redo, side ? size : 35, c.canRedo ? c.redo : null, inline: !side),
    ];
    return Material(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(8),
      child: side
        ? SingleChildScrollView(child: Column(children: [...toolButtons, ...shortcuts, ...history]))
        : LayoutBuilder(builder: (context, box) {
            final mainCount = toolButtons.length;
            final buttonWidth = math.min(size, box.maxWidth / mainCount);
            return Column(children: [
              Row(children: [...shortcuts, const Spacer(), ...history]),
              SizedBox(height: size, child: SingleChildScrollView(scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (final button in toolButtons)
                    SizedBox(width: buttonWidth, height: size, child: button),
                ]),
              )),
            ]);
          }),
    );
  }

  Widget _miniButton(String label, IconData icon, double size, VoidCallback? onTap, {bool selected = false, bool inline = false}) {
    final scheme = Theme.of(context).colorScheme;
    final color = onTap == null ? scheme.onSurface.withValues(alpha: .38)
        : selected ? scheme.primary : scheme.onSurface;
    return Tooltip(message: label, child: Semantics(
      button: true, selected: selected, label: label,
      child: InkWell(onTap: onTap, child: SizedBox(
        width: size, height: inline ? 34 : size,
        child: ExcludeSemantics(child: inline
          ? Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, size: 17, color: color),
              if (size > 40) ...[const SizedBox(width: 4), Text(label, style: TextStyle(fontSize: 11, color: color))],
            ])
          : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, size: 18, color: color),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, color: color)),
          if (selected) Container(width: 12, height: 1, color: color),
        ])),
      )),
    ));
  }

  IconData _penIcon(InkTool tool) => switch (tool) {
    InkTool.brush => Icons.brush, InkTool.pencil => Icons.edit,
    InkTool.crayon => Icons.draw, InkTool.fountain => Icons.edit_note, _ => Icons.edit_outlined,
  };

  Widget _actionRow(double size) {
    final page = c.page;
    final docs = c.session['documents'] == true;
    final presets = [...c.presets.where((p) => p.favorite), ...c.presets.where((p) => !p.favorite)];
    final actions = expanded
        ? docs && page != null
          ? <(String, IconData, VoidCallback?)>[
              ('참고창', Icons.picture_in_picture_alt_outlined, _pickReference),
              ('새 페이지', Icons.note_add_outlined, c.locked ? null : _newPage),
              ('PDF 삽입', Icons.picture_as_pdf_outlined, c.locked ? null : _insertPdf),
              ('그림 삽입', Icons.add_photo_alternate_outlined, c.locked ? null : _insertImage),
            ]
          : <(String, IconData, VoidCallback?)>[
              ('새 폴더', Icons.create_new_folder_outlined, () => folderEditor(context, c)),
              ('새 파일', Icons.note_add_outlined, _newDocument),
              ('파일 불러오기', Icons.file_open_outlined, _import),
            ]
        : <(String, IconData, VoidCallback?)>[
            ('발표', Icons.slideshow, () => setState(() { presenting = true; openPanel = null; })),
            ('책갈피', page?.bookmark == null ? Icons.bookmark_outline : Icons.bookmark,
              () => c.mutatePage((p) => p.bookmark = p.bookmark == null ? '페이지 ${c.pageIndex() + 1}' : null)),
            ('잠금', c.locked ? Icons.lock : Icons.lock_open, () => c.state('locked', !c.locked)),
            ('필기 숨김', Icons.draw_outlined, () => c.state('hideInk', !c.hideInk)),
            ('배경 숨김', Icons.grid_off, () => c.state('hideBackground', !c.hideBackground)),
            ('레이저', Icons.gesture, () => c.state('laser', !c.laser)),
            ('현재 도구 즐겨찾기', Icons.star_outline, () => c.favorite(ToolPreset(c.tool, c.color, c.width))),
            for (final p in presets)
              ('${toolNames[p.tool.index]} ${p.width}', p.favorite ? Icons.star : _penIcon(p.tool), () => c.usePreset(p)),
          ];
    return Align(alignment: c.leftHand ? Alignment.centerLeft : Alignment.centerRight,
      child: SingleChildScrollView(scrollDirection: Axis.horizontal,
        key: ValueKey(expanded),
        child: TweenAnimationBuilder<double>(tween: Tween(begin: expanded ? 0 : 1, end: 1),
          duration: expanded ? const Duration(milliseconds: 285) : Duration.zero,
          builder: (context, value, _) => Row(mainAxisSize: MainAxisSize.min, children: [
            for (final (i, action) in actions.indexed)
              Opacity(
                opacity: expanded ? (value * 1.65 - (c.leftHand ? i : actions.length - 1 - i) * .2).clamp(0.0, 1.0) : 1,
                child: Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child:
                  _actionCircle(action.$1, expanded ? size : math.min(44, size), icon: action.$2, outlined: expanded,
                    labeled: expanded || i < 6,
                    onTap: action.$3 == null ? null : () {
                      if (expanded) setState(() => expanded = false);
                      action.$3!();
                    },
                    onLongPress: expanded ? null : switch (action.$1) {
                      '책갈피' => _renameBookmark,
                      '레이저' => () => laserSettings(context, c),
                      _ => i >= 7 ? () => c.favorite(presets[i - 7]) : null,
                    },
                  )),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _actionCircle(String label, double size, {IconData? icon, bool filled = false,
      bool outlined = true, bool labeled = false, VoidCallback? onTap, VoidCallback? onLongPress}) {
    final theme = Theme.of(context);
    final stroke = theme.colorScheme.primary;
    final foreground = onTap == null ? theme.disabledColor : filled ? graphite
        : outlined ? stroke : theme.colorScheme.onSurface;
    final shape = CircleBorder(side: outlined && !filled ? BorderSide(color: stroke) : BorderSide.none);
    return Tooltip(message: label, child: Semantics(label: label, button: true, child: Material(
      color: filled ? alignGold : outlined ? theme.scaffoldBackgroundColor : theme.colorScheme.surface,
      shape: shape, clipBehavior: Clip.antiAlias,
      child: InkWell(customBorder: shape, onTap: onTap, onLongPress: onLongPress,
        child: SizedBox.square(dimension: size, child: Center(child: ExcludeSemantics(
          child: icon == null ? Text(label, style: TextStyle(color: foreground, fontSize: 12, fontWeight: FontWeight.w700))
            : labeled ? Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 16, color: foreground),
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 8, color: foreground)),
              ]) : Icon(icon, size: 20, color: foreground),
        )))),
    )));
  }

  Future<void> _renameBookmark() async {
    final page = c.page!;
    final docId = c.activeId!;
    final value = await askText(context, '책갈피', value: page.bookmark ?? '페이지 ${c.pageIndex() + 1}');
    if (mounted && value != null) c.mutatePage((p) => p.bookmark = value, documentId: docId, pageId: page.id);
  }
  Widget _emptyDocumentView()=>Center(child:Row(mainAxisSize:MainAxisSize.min,children:[
    TextButton(onPressed:()=>c.state('documents',false),child:const Text('폴더')),
    const SizedBox(width:12),FilledButton(onPressed:_newDocument,child:const Text('새 노트'))]));
  Future<void> _newDocument() async {
    final input=TextEditingController();var paper=c.settings['defaultPaper'] as String? ?? 'A4';var landscape=paper=='16:9';
    await panel<void>(context,'파일 만들기',(ctx)=>StatefulBuilder(builder:(context,set)=>Column(children:[
      TextField(controller:input,autofocus:true,decoration:const InputDecoration(labelText:'파일 이름')),
      const SizedBox(height:12),Row(children:[Expanded(child:DropdownButtonFormField<String>(initialValue:paper,items:[for(final p in ['A4','A5','16:9'])DropdownMenuItem(value:p,child:Text(p))],onChanged:(v)=>set((){paper=v!;landscape=paper=='16:9';}))),
        const SizedBox(width:16),IconButton(tooltip:landscape?'가로':'세로',onPressed:()=>set(()=>landscape=!landscape),icon:Icon(landscape?Icons.crop_landscape:Icons.crop_portrait))]),
      const SizedBox(height:20),Align(alignment:Alignment.centerRight,child:FilledButton(onPressed:(){
        var size=switch(paper){'A5'=>const Size(419.53,595.28),'16:9'=>const Size(960,540),_=>const Size(595.28,841.89)};
        if(landscape!=(size.width>size.height))size=Size(size.height,size.width);
        c.addDocument(input.text.trim().isEmpty?'새 노트':input.text.trim(),width:size.width,height:size.height);Navigator.pop(ctx);
      },child:const Text('만들기')))])));
    Future<void>.delayed(const Duration(milliseconds:400),input.dispose);
  }
  void _handedness() => panel<void>(context, '조작 방향', (ctx) => Column(children: [
    for (final left in [true, false]) ListTile(
      title: Text(left ? '왼손잡이용' : '오른손잡이용'),
      selected: c.leftHand == left,
      onTap: () { c.setting('leftHand', left); Navigator.pop(ctx); }),
  ]));

  Widget _toolPanel(String name, double maxHeight) {
    final tool = InkTool.values.byName(name);
    final pen = tool == InkTool.pen;
    final highlight = tool == InkTool.highlighter;
    final withColor = pen || highlight || tool == InkTool.shape || tool == InkTool.text;
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: math.max(72, maxHeight)),
        child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(10, 2, 10, 8), child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(child: Text('${toolNames[tool.index]} 설정', style: theme.textTheme.titleSmall)),
              IconButton(tooltip: '닫기', onPressed: _closePanel, icon: const Icon(Icons.close, size: 17),
                style: IconButton.styleFrom(visualDensity: VisualDensity.compact, minimumSize: const Size(32, 32))),
            ]),
            if (pen || tool == InkTool.lasso)
              Wrap(spacing: 4, children: [
                for (final type in pen ? WorkspaceController.penTools : WorkspaceController.selectionTools)
                  ChoiceChip(visualDensity: const VisualDensity(horizontal: -2, vertical: -2),
                    padding: const EdgeInsets.symmetric(horizontal: 2), labelPadding: const EdgeInsets.symmetric(horizontal: 5),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap, showCheckmark: false,
                    label: Text(toolNames[type.index], style: const TextStyle(fontSize: 11)),
                    selected: type == c.tool, onSelected: (_) => c.setTool(type)),
              ]),
            if (tool == InkTool.shape)
              DropdownButton<String>(isExpanded: true, value: c.shape, items: [
                for (final entry in const {'line':'직선','arrow':'화살표','rectangle':'사각형','circle':'원',
                  'triangle':'삼각형','star':'별','polygon':'다각형','hexagon':'육각형'}.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
              ], onChanged: (value) => c.setting('shape', value)),
            if (pen || highlight || tool == InkTool.eraser || tool == InkTool.shape)
              _slider('굵기', c.width, .5, 30, 'width', unit: 'pt'),
            if (withColor)
              Wrap(alignment: WrapAlignment.spaceBetween, children: [
                for (final value in [0xff29333d, 0xffffffff, 0xffb75e54, 0xfff2d34f, 0xff7299af, 0xff749782])
                  InkWell(onTap: () => c.setting('color', value), customBorder: const CircleBorder(),
                    child: Padding(padding: const EdgeInsets.all(5), child: Container(
                      width: 21, height: 21, decoration: BoxDecoration(shape: BoxShape.circle, color: Color(value),
                        border: Border.all(color: c.color == value ? theme.colorScheme.primary : theme.colorScheme.outline,
                          width: c.color == value ? 2 : 1))))),
                IconButton(tooltip: '사용자 지정 색상', onPressed: () async {
                  final value = await colorPanel(context, c);
                  if (value != null) c.setting('color', value);
                }, icon: const Icon(Icons.palette_outlined, size: 18)),
              ]),
            if (pen || highlight) SizedBox(height: 27, child: CustomPaint(
              painter: _StrokePreview(Color(c.color), c.width, highlight ? (c.settings['highlightOpacity'] as num?)?.toDouble() ?? .34 : 1),
            )),
            if (pen) _option('밑줄 자동 인식', 'autoUnderline'),
            if (highlight) ...[
              _slider('투명도', 1 - ((c.settings['highlightOpacity'] as num?)?.toDouble() ?? .34),
                .1, .9, 'highlightOpacity', invert: true),
              DropdownButton<String>(isExpanded: true, value: c.settings['highlightMode'] ?? 'free',
                items: [for (final entry in const {'free':'자유형','straight':'직선 보정','text':'텍스트 맞춤'}.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value))],
                onChanged: (value) => c.setting('highlightMode', value)),
              if (c.settings['highlightMode'] == 'text')
                DropdownButton<String>(isExpanded: true, value: c.settings['highlightFill'] ?? 'full',
                  items: [for (final entry in const {'full':'글자 높이','middle':'중간','bottom':'아래쪽'}.entries)
                    DropdownMenuItem(value: entry.key, child: Text(entry.value))],
                  onChanged: (value) => c.setting('highlightFill', value)),
            ],
            if (tool == InkTool.eraser) ...[
              DropdownButton<bool>(isExpanded: true, value: c.settings['wholeEraser'] == true,
                items: const [DropdownMenuItem(value: true, child: Text('획 전체')),
                  DropdownMenuItem(value: false, child: Text('부분 지우기'))],
                onChanged: (value) => c.setting('wholeEraser', value)),
              _option('형광펜만 지우기', 'highlightEraser'),
              TextButton(onPressed: c.locked ? null : _clearInk, child: const Text('현재 페이지 필기 지우기')),
            ],
            if (tool == InkTool.text) ...[
              TextButton(onPressed: () async {
                final name = await askText(context, '글꼴', value: c.settings['fontFamily'] ?? '', label: '설치된 글꼴 이름');
                if (name != null) c.setting('fontFamily', name.trim().isEmpty ? null : name.trim());
              }, child: Text(c.settings['fontFamily'] ?? '기본 글꼴')),
              _slider('글자 크기', (c.settings['textSize'] as num?)?.toDouble() ?? 18, 8, 72, 'textSize', unit: 'pt'),
              DropdownButton<String>(isExpanded: true, value: c.settings['textAlign'] ?? 'left',
                items: const [DropdownMenuItem(value: 'left', child: Text('왼쪽 정렬')),
                  DropdownMenuItem(value: 'center', child: Text('가운데 정렬')),
                  DropdownMenuItem(value: 'right', child: Text('오른쪽 정렬'))],
                onChanged: (value) => c.setting('textAlign', value)),
            ],
            if (tool == InkTool.shape) _option('자 · 각도기', 'guides'),
          ],
        )),
      ),
    );
  }

  Widget _option(String label, String key, {bool fallback = false}) => SwitchListTile(
    dense: true, contentPadding: EdgeInsets.zero, title: Text(label),
    value: c.settings[key] as bool? ?? fallback, onChanged: (value) => c.setting(key, value),
  );

  Widget _slider(String label, double value, double min, double max, String key,
      {String unit = '', bool invert = false}) => Row(children: [
    Text(label),
    Expanded(child: Slider(value: value.clamp(min, max), min: min, max: max,
      onChanged: (value) => c.setting(key, invert ? 1 - value : value))),
    Text(invert ? '${(value * 100).round()}%' : '${value.toStringAsFixed(1)} $unit'),
  ]);

  Future<void> _clearInk() async {
    final id = c.activeId;
    final page = c.page;
    if (page != null && await confirmDelete(context, '현재 페이지의 필기를 모두 지울까요?') && mounted) {
      c.mutatePage((p) => p.strokes.clear(), documentId: id, pageId: page.id);
    }
  }

  void _menu()=>panel<void>(context,'Align Notes',(ctx)=>Column(children:[
    ListTile(leading:const Icon(Icons.file_open_outlined),title:const Text('가져오기'),onTap:(){Navigator.pop(ctx);_import();}),
    if (c.inDocuments) ListTile(leading: const Icon(Icons.crop_free), title: const Text('Figure 영역'),
      onTap: () { Navigator.pop(ctx); c.setTool(InkTool.figure); }),
    if(c.inDocuments)ListTile(leading:const Icon(Icons.document_scanner_outlined),title:const Text('글자 인식'),onTap:(){Navigator.pop(ctx);_recognizePage();}),
    if(c.inDocuments)ListTile(leading:const Icon(Icons.description_outlined),title:const Text('페이지 설정'),onTap:(){Navigator.pop(ctx);_pageSettings();}),
    if (!c.inDocuments) ListTile(leading: const Icon(Icons.grid_view), title: const Text('폴더 관리'), onTap: () {Navigator.pop(ctx); _togglePanel('manage');}),
    ListTile(leading:const Icon(Icons.settings_outlined),title:const Text('설정'),onTap:(){Navigator.pop(ctx);_settings();}),
    ListTile(leading:const Icon(Icons.save_outlined),title:const Text('지금 저장'),onTap:(){c.flush();Navigator.pop(ctx);}),
    if(!c.inDocuments)ListTile(leading:const Icon(Icons.undo),title:const Text('배치 실행 취소'),onTap:(){c.undoMap();Navigator.pop(ctx);}),
  ]));
  void _settings()=>panel<void>(context,'설정',(ctx)=>StatefulBuilder(builder:(context,set)=>Column(children:[
    for(final entry in {'dark':'다크 모드','night':'문서 야간 보기','leftHand':'왼손잡이','portraitSideTools':'세로 화면 측면 도구','autoHide':'자동 숨김','smooth':'글씨 보정','dehook':'갈고리 제거','guides':'자 · 각도기','palmRejection':'손바닥 방지'}.entries)
      SwitchListTile(title:Text(entry.value),value:entry.key=='autoHide'||entry.key=='smooth'||entry.key=='dehook'||entry.key=='palmRejection'?c.settings[entry.key]!=false:c.settings[entry.key]==true,
        onChanged:(v){c.setting(entry.key,v);set((){});}),
    ListTile(title:const Text('도구 크기'),trailing:DropdownButton<double>(value:(c.settings['toolSize'] as num?)?.toDouble()??48,items:const [DropdownMenuItem(value:48,child:Text('기본')),DropdownMenuItem(value:56,child:Text('크게')),DropdownMenuItem(value:64,child:Text('더 크게'))],onChanged:(v){c.setting('toolSize',v);set((){});})),
    ListTile(title:const Text('기본 용지'),trailing:DropdownButton<String>(value:c.settings['defaultPaper']??'A4',items:[for(final p in ['A4','A5','16:9'])DropdownMenuItem(value:p,child:Text(p))],onChanged:(v){c.setting('defaultPaper',v);set((){});})),
    ListTile(title:const Text('기본 글꼴'),subtitle:Text(c.settings['fontFamily']??'시스템'),onTap:()async{final value=await askText(context,'기본 글꼴',value:c.settings['fontFamily']??'',label:'설치된 글꼴 이름');if(value!=null){c.setting('fontFamily',value);set((){});}}),
    ListTile(title:const Text('저장 · 복원'),subtitle:const Text('로컬 자동 저장 · 이중 복구본'),trailing:const Icon(Icons.check_circle_outline),onTap:c.flush),
    ListTile(title:const Text('내보내기 기본값'),trailing:DropdownButton<String>(value:c.settings['exportDefault']??'pdf',items:[for(final p in ['pdf','pptx','png','align'])DropdownMenuItem(value:p,child:Text(p.toUpperCase()))],onChanged:(v){c.setting('exportDefault',v);set((){});})),
    const ListTile(title:Text('계정 · 동기화'),subtitle:Text('로컬 저장 사용 중. 계정 · 기기 동기화는 아직 지원하지 않습니다.')),
  ])));
  Future<void> _pickReference() async {
    String query = '';
    final id = await panel<String>(context, '참고창에서 열기', (ctx) => StatefulBuilder(
      builder: (context, update) {
        final docs = c.data.documents.values.where((doc) => doc.title.toLowerCase().contains(query)).toList();
        return Column(children: [
          TextField(decoration: const InputDecoration(hintText: '저장된 문서 검색'),
            onChanged: (value) => update(() => query = value.trim().toLowerCase())),
          SizedBox(height: math.min(280, MediaQuery.sizeOf(context).height * .46), child:
            docs.isEmpty ? const Center(child: Text('표시할 문서가 없습니다.'))
              : ListView.builder(itemCount: docs.length, itemBuilder: (context, index) {
                  final doc = docs[index];
                  return ListTile(leading: const Icon(Icons.description_outlined),
                    title: Text(doc.title), onTap: () => Navigator.pop(ctx, doc.id));
                })),
        ]);
      },
    ));
    if (mounted && id != null && c.data.documents.containsKey(id)) {
      setState(() => referenceId = id);
    }
  }

  Future<void> _newPage() async {
    var paper = '현재 페이지';
    var landscape = c.page!.displayWidth > c.page!.displayHeight;
    final current = Size(c.page!.displayWidth, c.page!.displayHeight);
    final choice = await panel<Size>(context, '새 페이지', (ctx) => StatefulBuilder(
      builder: (context, update) => Column(children: [
        DropdownButtonFormField<String>(initialValue: paper, decoration: const InputDecoration(labelText: '용지 크기'),
          items: [for (final name in ['현재 페이지', 'A4', 'A5', '16:9']) DropdownMenuItem(value: name, child: Text(name))],
          onChanged: (value) => update(() { paper = value!; landscape = paper == '현재 페이지' ? current.width > current.height : paper == '16:9'; })),
        SwitchListTile(title: const Text('가로 방향'), value: landscape, onChanged: (value) => update(() => landscape = value)),
        FilledButton(onPressed: () {
          var size = switch (paper) {
            'A4' => const Size(595.28, 841.89),
            'A5' => const Size(419.53, 595.28),
            '16:9' => const Size(960, 540),
            _ => current,
          };
          if ((size.width > size.height) != landscape) size = size.flipped;
          Navigator.pop(ctx, size);
        }, child: const Text('삽입')),
      ]),
    ));
    if (mounted && choice != null) c.addPage(size: choice);
  }

  Future<void> _import() async {
    final service = transfer;
    if (service == null) return;
    final files = await service.pickFiles();
    for (final file in files) {
      if (!mounted) return;
      if (file.name.toLowerCase().endsWith('.pdf')) {
        List<NotePage>? all;
        await run('PDF 읽기', () async { all = await widget.pdf!.importPdf(file.bytes); });
        if (all == null || !mounted) continue;
        final selected = await _selectImportPages(all!);
        if (selected == null || selected.isEmpty || !mounted) continue;
        c.addDocument(file.name, pages: selected);
      } else {
        await run('가져오기', () async {
          final doc = await service.import(file.name, file.bytes);
          if (mounted && doc?.metadata['importNotice'] is String) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(doc!.metadata['importNotice'])));
          }
        });
      }
    }
  }

  Future<void> _insertPdf() async {
    final pdf = widget.pdf;
    final doc = c.active;
    if (pdf == null || doc == null || c.locked) return;
    final current = c.page!.id;
    final result = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['pdf']);
    if (result.isEmpty || !mounted) return;
    List<NotePage>? added;
    await run('PDF 읽기', () async { added = await pdf.importPdf(await result.first.readAsBytes()); });
    if (!mounted || added == null || added!.isEmpty || !identical(c.data.documents[doc.id], doc)) return;
    final original = List<NotePage>.of(doc.pages);
    final insertion = original.indexWhere((p) => p.id == current) + 1;
    final ordered = List<NotePage>.of(original)..insertAll(insertion > 0 ? insertion : original.length, added!);
    final inserted = added!.map((p) => p.id).toSet();
    final marked = <String>{};
    final choice = await panel<List<NotePage>>(context, 'PDF 삽입 · 페이지 순서', (ctx) => StatefulBuilder(
      builder: (context, update) => Column(children: [
        SizedBox(height: math.min(360, MediaQuery.sizeOf(context).height * .52),
          child: ReorderableListView.builder(
            buildDefaultDragHandles: false,
            itemCount: ordered.length,
            onReorderItem: (from, to) => update(() {
              final moved = ordered[from];
              final ids = marked.contains(moved.id) ? marked : {moved.id};
              final target = to > from ? to + 1 : to;
              final before = ordered.take(target).where((p) => ids.contains(p.id)).length;
              final pages = ordered.where((p) => ids.contains(p.id)).toList();
              ordered.removeWhere((p) => ids.contains(p.id));
              ordered.insertAll((target - before).clamp(0, ordered.length), pages);
            }),
            itemBuilder: (context, index) {
              final page = ordered[index];
              return ReorderableDelayedDragStartListener(
                key: ValueKey(page.id), index: index,
                child: ListTile(
                  leading: Row(mainAxisSize: MainAxisSize.min, children: [
                    Checkbox(value: marked.contains(page.id),
                      onChanged: (value) => update(() { if (value == true) { marked.add(page.id); } else { marked.remove(page.id); } })),
                    SizedBox(width: 30, height: 42, child: RotatedBox(
                      quarterTurns: page.quarterTurns,
                      child: FutureBuilder(future: pdf.render(page, width: 110), builder: (context, snapshot) {
                        final data = snapshot.data;
                        return data == null
                          ? ColoredBox(color: Color(page.paperColor), child: const Icon(Icons.description_outlined, size: 16, color: graphite))
                          : Image.memory(data, fit: BoxFit.contain, gaplessPlayback: true);
                      }),
                    )),
                  ]),
                  title: Text('${index + 1}쪽'),
                  subtitle: inserted.contains(page.id) ? const Text('새로 삽입') : null,
                  trailing: const Icon(Icons.drag_handle),
                ),
              );
            },
          ),
        ),
        FilledButton(onPressed: () => Navigator.pop(ctx, ordered), child: const Text('삽입')),
      ]),
    ));
    if (mounted && choice != null) {
      final saved = c.replacePageOrder(doc.id, original, choice);
      if (saved && c.activeId == doc.id) setState(() => openPanel = 'manage');
      if (!saved) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('문서가 바뀌었습니다. PDF 삽입을 다시 시도해 주세요.')));
    }
  }

  Future<void> _insertImage() async {
    final service = transfer;
    final doc = c.active;
    final page = c.page;
    if (service == null || doc == null || page == null || c.locked) return;
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['png', 'jpg', 'jpeg']);
    if (!mounted || files.isEmpty) return;
    await run('그림 삽입', () async {
      final object = await service.imageObject(await files.first.readAsBytes(), maxSize: Size(page.width * .75, page.height * .75));
      object.x = (page.width - object.width) / 2;
      object.y = (page.height - object.height) / 2;
      c.mutatePage((page) => page.objects.add(object), documentId: doc.id, pageId: page.id);
      c.setTool(InkTool.lasso);
    });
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
      if(c.active!=null)for(final format in ['PDF','PDF + 대본','대본 TXT','PPTX','PNG','JPG'])ListTile(title:Text(format),onTap:(){Navigator.pop(ctx);_exportFormat(format);}),
      ListTile(title:const Text('Align 원본 · 전체 공간'),onTap:(){Navigator.pop(ctx);_exportFormat('ALIGN');})]));
  }
  void _exportFormat(String format){if(transfer==null)return;run('$format 내보내기',()async{
    final service=transfer!,doc=c.active;
    if(format=='ALIGN'){await service.saveAs('Align Notes.align',await service.exportWorkspace());return;}
    if(doc==null)return;
    final title=doc.title.replaceFirst(RegExp(r'\.[a-zA-Z0-9]+$'),'');
    switch(format){
      case 'PDF':await service.saveAs('$title.pdf',await service.exportPdf(doc));
      case 'PDF + 대본':await service.saveAs('$title.zip',await service.exportPresentationBundle(doc,title));
      case '대본 TXT':await service.saveAs('$title.txt',service.exportScript(doc));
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


class _StrokePreview extends CustomPainter {
  final Color color;
  final double width, opacity;
  const _StrokePreview(this.color, this.width, this.opacity);

  @override
  void paint(Canvas canvas, Size size) {
    final paper = Offset.zero & size;
    canvas.drawRRect(RRect.fromRectAndRadius(paper, const Radius.circular(4)), Paint()..color = const Color(0xfffaf8f0));
    final y = size.height / 2;
    final path = Path()..moveTo(8, y + 3)
      ..cubicTo(size.width * .24, y - 13, size.width * .26, y + 13, size.width * .48, y)
      ..cubicTo(size.width * .65, y - 10, size.width * .78, y + 12, size.width - 8, y - 4);
    canvas.drawPath(path, Paint()..color = color.withValues(alpha: opacity)
      ..strokeWidth = width.clamp(1, 15)..strokeCap = StrokeCap.round..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(covariant _StrokePreview old) => old.color != color || old.width != width || old.opacity != opacity;
}
