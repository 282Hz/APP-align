import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import '../../app/theme.dart';
import '../../core/ids.dart';
import '../../models/workspace.dart';
import '../../services/pdf_service.dart';
import '../../services/ocr_service.dart';
import '../../services/transfer_service.dart';
import '../../services/workspace_controller.dart';
import '../../widgets/panels.dart';
import '../document/b_panel.dart';
import '../document/document_view.dart';
import '../document/page_surface.dart';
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
  bool immersive = false, presenting = false, busy = false, searching = false;
  String get category => c.session['toolCategory'] as String? ?? 'ink';
  bool presentationActions = false, includeGrid = false;
  double exportWidth = 1800;
  String query='',busyLabel='';
  String? openPanel, referenceId;
  final searchInput=TextEditingController();
  List<({WorkspaceNode node,NotePage? page,String text,Rect? rect})> results=[];
  int searchGeneration=0;
  @override void initState(){super.initState();WidgetsBinding.instance.addObserver(this);c.session['laser']=false;}
  @override void dispose(){WidgetsBinding.instance.removeObserver(this);searchInput.dispose();super.dispose();}
  @override void didChangeAppLifecycleState(AppLifecycleState state){if(state!=AppLifecycleState.resumed)c.flush();}
  @override Future<AppExitResponse> didRequestAppExit() async {await c.flush();return AppExitResponse.exit;}
  @override void didHaveMemoryPressure(){widget.pdf?.trim();PaintingBinding.instance.imageCache.clear();}
  Future<void> run(String label,Future<void> Function() action) async {
    setState((){busy=true;busyLabel=label;});
    try{await action();}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$label 실패: $e'),duration:const Duration(seconds:6)));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) => PopScope(
      canPop: openPanel == null && !immersive,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (openPanel != null) {
          _closePanel();
        } else if (immersive) {
          setState(() => immersive = false);
        }
      },
      child: Scaffold(body: SafeArea(child: Column(children: [
        if (!presenting && !immersive) _header(),
        if (!presenting && !immersive && c.inDocuments) _tabs(),
        if (c.saveError != null && !immersive)
          MaterialBanner(content: Text(c.saveError!), actions: [
            TextButton(onPressed: c.flush, child: const Text('다시 저장')),
          ]),
        Expanded(child: LayoutBuilder(builder: (context, box) {
          final side = MediaQuery.orientationOf(context) == Orientation.landscape ||
              c.settings['portraitSideTools'] == true;
          final left = c.leftHand;
          final tools = !presenting && !searching && !immersive;
          final size = math.max(44.0, number(c.settings['toolSize'], 48));
          final dockWidth = side && c.inDocuments ? size * 2 : size;
          final dockHeight = size * (c.inDocuments ? 2 : 1);
          final reserve = c.inDocuments ? 56.0 : 4.0;
          final inset = side ? dockWidth + reserve : dockHeight + reserve;
          final name = openPanel;
          return Stack(children: [
            Positioned.fill(
              left: tools && side && left ? inset : 0,
              right: tools && side && !left ? inset : 0,
              bottom: tools && !side ? inset : 0,
              child: presenting && c.active != null
                  ? PresentationView(controller: c, pdf: widget.pdf, onExit: () {
                      c.state('laser', false);
                      setState(() => presenting = false);
                    })
                  : searching ? _searchResults()
                  : c.inDocuments ? _documents()
                  : c.session['documents'] == true ? _emptyDocumentView()
                  : MindmapView(controller: c),
            ),
            if (tools) Positioned(
              key: const ValueKey('mini-b'),
              left: side && !left ? null : 4,
              right: side && left ? null : 4,
              top: side ? 4 : null,
              bottom: 4,
              width: side ? dockWidth : null,
              child: Opacity(opacity: name == null ? 1 : 0,
                child: side ? Align(alignment: left ? Alignment.centerLeft : Alignment.centerRight,
                  child: _dock(side, size)) : _dock(side, size)),
            ),
            if (tools && c.inDocuments) Positioned(
              left: side ? (left ? dockWidth + 7 : null) : 6,
              right: side ? (left ? null : dockWidth + 7) : 6,
              top: side ? 8 : null,
              bottom: side ? 8 : dockHeight + 9,
              width: side ? 46 : null,
              child: Opacity(opacity: name == null ? 1 : 0, child: _specialTabs(side)),
            ),
            if (!presenting && !immersive)
              Positioned.fill(child: FigureLayer(controller: c, pdf: widget.pdf)),
            if (c.data.documents.containsKey(referenceId))
              ReferenceWindow(key: ValueKey(referenceId), viewport: box.biggest,
                controller: c, pdf: widget.pdf, documentId: referenceId!,
                hidden: presenting || immersive, onClose: () => setState(() => referenceId = null)),
            if (immersive) Positioned(
              right: 8, bottom: 8,
              child: _miniButton('확대 해제', Icons.fullscreen_exit, 70,
                () => setState(() => immersive = false), floating: true),
            ),
            if (tools && name != null)
              Positioned.fill(child: BigBOverlay(
                key: ValueKey(name),
                side: side, left: left, onClose: _closePanel,
                minHeight: side ? math.min(box.maxHeight, size * 5 + 8) : dockHeight + reserve,
                wide: name == 'manage' || name == 'script',
                child: _panelContents(name, box.biggest),
              )),
            if (busy) Positioned.fill(child: AbsorbPointer(child: ColoredBox(
              color: Colors.black26, child: Center(child: Card(child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const CircularProgressIndicator(), const SizedBox(height: 16), Text(busyLabel),
                ]),
              ))),
            ))),
          ]);
        })),
      ]))),
    ),
  );

  Widget _header() => Material(
    color: Theme.of(context).colorScheme.surface,
    child: SizedBox(height: 50, child: Row(children: [
      IconButton(tooltip: '메뉴', onPressed: _menu, icon: const Icon(Icons.menu)),
      Expanded(child: searching ? TextField(controller: searchInput, autofocus: true,
        decoration: const InputDecoration(hintText: '검색', isDense: true), onChanged: _search) : _breadcrumb()),
      IconButton(tooltip: '실행 취소', onPressed: c.inDocuments
          ? (c.canUndo ? c.undo : null) : (c.canUndoMap ? c.undoMap : null), icon: const Icon(Icons.undo, size: 20)),
      IconButton(tooltip: '다시 실행', onPressed: c.inDocuments
          ? (c.canRedo ? c.redo : null) : (c.canRedoMap ? c.redoMap : null), icon: const Icon(Icons.redo, size: 20)),
      IconButton(tooltip: searching ? '검색 종료' : '검색', onPressed: () {
        setState(() { searching = !searching; openPanel = null; });
        if (!searching) { searchGeneration++; query = ''; searchInput.clear(); }
      }, icon: Icon(searching ? Icons.close : Icons.search)),
      IconButton(tooltip: '공유', onPressed: _export, icon: const Icon(Icons.ios_share)),
    ])),
  );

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
  void _switchView() {
    _closePanel();
    c.state('documents', c.session['documents'] != true);
  }

  Widget _tabs() => DragTarget<String>(
    onWillAcceptWithDetails: (details) => details.data == 'reference:$referenceId',
    onAcceptWithDetails: (_) {
      final id = referenceId;
      if (id == null) return;
      setState(() => referenceId = null);
      c.openDocument(id);
    },
    builder: (context, _, _) => SizedBox(height: 44, child: ListView(
    scrollDirection: Axis.horizontal,
    children: [
      _miniButton('문서', Icons.folder_open_outlined, 48, _switchView, onLongPress: _handedness),
      for (final id in c.tabs)
        DragTarget<String>(
          onWillAcceptWithDetails: (details) => details.data != id && c.tabs.contains(details.data),
          onAcceptWithDetails: (details) => c.reorderTab(details.data, id),
          builder: (context, candidates, _) => LongPressDraggable<String>(
            delay: Duration(milliseconds: Theme.of(context).platform == TargetPlatform.windows ? 0 : 400),
            data: id,
            feedback: Material(color: alignGold, borderRadius: BorderRadius.circular(8),
              child: Padding(padding: const EdgeInsets.all(12), child: Text(c.data.documents[id]!.title))),
            child: InkWell(onTap: () => c.openDocument(id), child: Container(
              constraints: const BoxConstraints(minWidth: 102, maxWidth: 180),
              padding: const EdgeInsets.only(left: 8),
              decoration: BoxDecoration(
                color: c.activeId == id ? alignGold.withValues(alpha: .32) : null,
                border: Border(bottom: BorderSide(
                  color: c.activeId == id || candidates.isNotEmpty ? alignGold : Colors.transparent, width: 2))),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(child: Text(c.data.documents[id]!.title, maxLines: 1,
                  overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))),
                IconButton(tooltip: '탭 닫기', onPressed: () {
                  _closePanel();
                  c.closeDocument(id);
                }, icon: const Icon(Icons.close, size: 15)),
              ]),
            )),
          ),
        ),
      IconButton(tooltip: '탭 추가', onPressed: _switchView, icon: const Icon(Icons.add, size: 20)),
    ],
  )));

  Widget _documents(){
    final split=c.session['split'] as String?;
    final storedPair=List<String>.from(c.session['splitPair']??[]);
    final hasSplit=storedPair.length==2&&storedPair.every(c.data.documents.containsKey);
    Widget pane(String id)=>DocumentView(key:ValueKey(id),controller:c,pdf:widget.pdf,documentId:id);
    return LayoutBuilder(builder:(context,box)=>DragTarget<String>(onWillAcceptWithDetails:(d)=>c.data.documents.containsKey(d.data),onAcceptWithDetails:(d){
      final local=(context.findRenderObject() as RenderBox?)?.globalToLocal(d.offset)??Offset.zero;
      if ((d.data == c.activeId || local.dx > box.maxWidth * .28 && local.dx < box.maxWidth * .72) &&
          local.dy > box.maxHeight * .22 && local.dy < box.maxHeight * .78) {
        setState(() => referenceId = d.data);
        return;
      }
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
  void _showPanel(String name) => setState(() => openPanel = name);

  void _selectCategory(String value) {
    _closePanel();
    presentationActions = false;
    c.state('toolCategory', value);
    if (value == 'move') _selectTool(InkTool.hand);
    if (value == 'ink' && !c.laser && ![
      InkTool.pen, InkTool.highlighter, InkTool.eraser,
    ].contains(c.toolGroup(c.tool))) {
      _selectTool(c.lastTool(InkTool.pen));
    }
    if (value == 'edit') _showPanel('manage');
  }

  void _selectTool(InkTool tool) {
    if (c.laser) c.state('laser', false);
    c.setTool(tool);
  }

  void _inkTool(InkTool group) {
    final selected = c.tool;
    _selectTool(c.toolGroup(selected) == group && selected != InkTool.underline
      ? selected : c.lastTool(group));
  }

  Widget _dock(bool side, double size) {
    final folders = !c.inDocuments;
    final themes = folders ? [
      _miniButton('새 폴더', Icons.create_new_folder_outlined, size, () => folderEditor(context, c)),
      _miniButton('새 파일', Icons.note_add_outlined, size, _newDocument),
      _miniButton('불러오기', Icons.file_open_outlined, size, _import),
      _miniButton('폴더', Icons.folder_open_outlined, size, _switchView, onLongPress: _handedness),
    ] : [
      for (final (key, label, icon) in const [
        ('move', '이동', Icons.pan_tool_outlined), ('ink', '필기', Icons.edit_outlined),
        ('insert', '삽입', Icons.add_box_outlined), ('edit', '편집', Icons.dashboard_outlined),
        ('view', '보기', Icons.visibility_outlined),
      ])
        _miniButton(label, icon, size, () => _selectCategory(key), selected: category == key),
    ];
    final tools = folders ? <Widget>[] : _categoryTools(size);
    Widget strip(List<Widget> buttons, {bool scroll = false}) {
      if (side) return SizedBox(width: size, child: Column(mainAxisSize: MainAxisSize.min, children: buttons));
      if (scroll) return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(mainAxisSize: MainAxisSize.min, children: buttons),
      );
      return Row(children: [for (final button in buttons) Expanded(child: button)]);
    }
    final cross = Theme.of(context).dividerColor.withValues(alpha: .22);
    return Material(
      color: Theme.of(context).colorScheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9), side: BorderSide(color: cross)),
      clipBehavior: Clip.antiAlias,
      child: side
          ? SingleChildScrollView(child: Row(mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center, children: [
                if (c.leftHand) strip(themes),
                if (tools.isNotEmpty) strip(tools),
                if (!c.leftHand) strip(themes),
              ]))
          : Column(mainAxisSize: MainAxisSize.min, children: [
              if (tools.isNotEmpty) strip(tools, scroll: category == 'view' || category == 'insert'),
              strip(themes),
            ]),
    );
  }

  List<Widget> _categoryTools(double size) {
    Widget tool(String label, IconData icon, InkTool group) => _miniButton(label, icon, size,
      () => _inkTool(group), onDoubleTap: () { _inkTool(group); _showPanel(group.name); },
      selected: !c.laser && c.toolGroup(c.tool) == group);
    final unlocked = !c.locked;
    return switch (category) {
      'ink' => [
        tool('펜', _penIcon(c.tool), InkTool.pen),
        tool('형광펜', Icons.border_color, InkTool.highlighter),
        _miniButton('레이저', Icons.adjust, size, () => c.state('laser', true),
          onDoubleTap: () { c.state('laser', true); _showPanel('laser'); }, selected: c.laser),
        tool('지우개', Icons.auto_fix_normal, InkTool.eraser),
      ],
      'insert' => [
        _miniButton('메모', Icons.sticky_note_2_outlined, size, unlocked ? _insertMemo : null),
        tool('도형', Icons.category_outlined, InkTool.shape),
        _miniButton('이미지', Icons.image_outlined, size, unlocked ? () => _selectTool(InkTool.figure) : null,
          selected: c.tool == InkTool.figure),
        _miniButton('파일', Icons.file_open_outlined, size, unlocked ? _insertFile : null),
      ],
      'edit' => [
        _miniButton('페이지', Icons.dashboard_outlined, size, () => _showPanel('manage')),
        _miniButton('용지', Icons.description_outlined, size, unlocked ? _pageSettings : null),
      ],
      'view' => [
        _miniButton(c.locked ? '잠금 해제' : '잠금', c.locked ? Icons.lock : Icons.lock_open, size,
          () => c.state('locked', !c.locked), selected: c.locked),
        _miniButton('확대', Icons.fullscreen, size, () => setState(() => immersive = true)),
        _miniButton('발표', Icons.slideshow, size,
          () => setState(() => presentationActions = !presentationActions), selected: presentationActions),
        _miniButton(c.hideInk ? '필기 표시' : '필기 숨김', Icons.draw_outlined, size,
          () => c.state('hideInk', !c.hideInk), selected: c.hideInk),
        _miniButton(c.gridFor(c.activeId!) == null ? '그리드 표시' : '그리드 숨김',
          Icons.grid_on, size, () {
            if (c.gridFor(c.activeId!) == null) {
              _showPanel('grid');
            } else {
              c.hideGrid(c.activeId!);
            }
          }, selected: c.gridFor(c.activeId!) != null),
      ],
      _ => [],
    };
  }

  Widget _specialTabs(bool side) {
    Widget action(String label, IconData icon, VoidCallback onTap, {bool selected = false}) =>
      _miniButton(label, icon, 44, onTap, floating: true, selected: selected);
    final group = c.toolGroup(c.tool);
    final options = <Widget>[
      if (category == 'move') ...[
        action('올가미', Icons.gesture, () => _selectTool(InkTool.lasso), selected: c.tool == InkTool.lasso),
        action('사각 선택', Icons.select_all, () => _selectTool(InkTool.rectangleSelect), selected: c.tool == InkTool.rectangleSelect),
        action('참고창', Icons.picture_in_picture_alt_outlined, _pickReference),
      ],
      if (category == 'ink' && c.laser)
        for (final (value, label, icon) in _laserStyles)
          action(label, icon, () => c.setting('laserStyle', value), selected: c.settings['laserStyle'] == value),
      if (category == 'ink' && !c.laser && group == InkTool.eraser)
        for (final (whole, label, icon) in const [
          (true, '획 지우기', Icons.gesture), (false, '영역 지우기', Icons.auto_fix_normal),
        ])
          action(label, icon, () => c.setting('wholeEraser', whole), selected: (c.settings['wholeEraser'] == true) == whole),
      if ((category == 'ink' && !c.laser && (group == InkTool.pen || group == InkTool.highlighter)) ||
          (category == 'insert' && group == InkTool.shape))
        for (final preset in c.presets.where((p) => c.toolGroup(p.tool) == group).toList()
          ..sort((a, b) => (b.favorite ? 1 : 0).compareTo(a.favorite ? 1 : 0)))
          _miniButton(toolNames[preset.tool.index], group == InkTool.shape ? Icons.category_outlined
              : group == InkTool.highlighter ? Icons.border_color : _penIcon(preset.tool),
            44, () => c.usePreset(preset), floating: true, tint: Color(preset.color),
            selected: preset.key == c.currentPreset.key),
      if (category == 'insert' && group == InkTool.figure) ...[
        if (Platform.isAndroid) action('촬영', Icons.photo_camera_outlined, () => _insertImage(camera: true)),
        action('갤러리', Icons.photo_library_outlined, () => _insertImage(gallery: true)),
        action('그림 파일', Icons.add_photo_alternate_outlined, _insertImage),
        action('Figure 영역', Icons.crop_free, () => _selectTool(InkTool.figure), selected: true),
      ],
      if (category == 'insert' && group == InkTool.shape)
        action('자 · 각도기', Icons.straighten, () => c.setting('guides', !c.guides), selected: c.guides),
      if (category == 'view' && presentationActions) ...[
        action('시작', Icons.play_arrow, () {
          c.state('laser', false);
          setState(() { presenting = true; openPanel = null; });
        }),
        action('대본 편집', Icons.notes, () => _showPanel('script')),
      ],
    ];
    if (options.isEmpty) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.center,
      child: SingleChildScrollView(
        key: PageStorageKey(('special', category, group, c.laser)),
        scrollDirection: side ? Axis.vertical : Axis.horizontal,
        child: Flex(direction: side ? Axis.vertical : Axis.horizontal, mainAxisSize: MainAxisSize.min,
          children: [for (final option in options) Padding(
            padding: side ? const EdgeInsets.symmetric(vertical: 2) : const EdgeInsets.symmetric(horizontal: 2),
            child: option,
          )]),
      ),
    );
  }

  static const _laserStyles = [
    ('dot', '점', Icons.fiber_manual_record), ('ring', '원', Icons.radio_button_unchecked),
    ('tail', '궤적', Icons.gesture),
  ];

  Widget _miniButton(String label, IconData icon, double size, VoidCallback? onTap, {
    bool selected = false, bool floating = false, Color? tint, VoidCallback? onDoubleTap, VoidCallback? onLongPress,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final color = onTap == null ? scheme.onSurface.withValues(alpha: .38) : tint ?? scheme.onSurface;
    final radius = BorderRadius.circular(floating ? 22 : 8);
    return Tooltip(message: label, excludeFromSemantics: true, child: Semantics(
      button: true, selected: selected, label: label,
      child: Material(
        color: selected ? alignGold.withValues(alpha: c.dark ? .24 : .42)
            : floating ? scheme.surface : Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: radius,
          side: floating ? BorderSide(color: scheme.outlineVariant) : BorderSide.none),
        child: InkWell(borderRadius: radius, onTap: onTap, onDoubleTap: onDoubleTap, onLongPress: onLongPress,
          child: SizedBox(width: size, height: size, child: ExcludeSemantics(child: Column(
            mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, size: 20, color: color),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child: FittedBox(fit: BoxFit.scaleDown,
                child: Text(label, maxLines: 1, style: TextStyle(fontSize: 10.5, color: scheme.onSurface)))),
            ],
          ))),
        ),
      ),
    ));
  }

  IconData _penIcon(InkTool tool) => switch (tool) {
    InkTool.brush => Icons.brush, InkTool.pencil => Icons.edit,
    InkTool.crayon => Icons.draw, InkTool.fountain => Icons.edit_note, _ => Icons.edit_outlined,
  };

  Widget _panelContents(String name, Size viewport) {
    if (name == 'manage' || name == 'script') {
      return SizedBox(height: math.min(viewport.height * .84, 480), child: BPanel(
        key: ValueKey((name, c.activeId)), controller: c, pdf: widget.pdf,
        showScript: name == 'script', onClose: _closePanel,
        onImport: _insertPdf, onExtract: _extract,
        onNewPage: _newPage, onPageSettings: _pageSettings,
      ));
    }
    if (name == 'grid') return _gridPanel();
    if (name == 'laser') return _laserPanel();
    if (name == 'export') return _exportPanel();
    return _toolPanel(name);
  }

  Widget _gridPanel() {
    final selected = c.settings['recentGrid'] as String? ?? 'gridMedium';
    return _details('그리드 설정', Column(children: [
      LayoutBuilder(builder: (context, constraints) {
        final width = math.min(112.0, (constraints.maxWidth - 8) / 3);
        final scheme = Theme.of(context).colorScheme;
        return Wrap(alignment: WrapAlignment.center, spacing: 4, runSpacing: 4, children: [
          for (final preset in GridPreset.values)
            SizedBox(width: width, height: 63, child: OutlinedButton(
              key: ValueKey(preset),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.all(4),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
                backgroundColor: preset.name == selected ? alignGold.withValues(alpha: .27) : scheme.surface,
                side: BorderSide(color: preset.name == selected ? scheme.primary : scheme.outlineVariant),
              ),
              onPressed: () => c.setting('recentGrid', preset.name),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                SizedBox(width: width, height: 31,
                  child: CustomPaint(painter: GridPainter(preset, preview: true))),
                FittedBox(fit: BoxFit.scaleDown, child: Text(preset.label, style: const TextStyle(fontSize: 11))),
              ]),
            )),
        ]);
      }),
      Wrap(spacing: 6, children: [
        FilledButton.tonal(onPressed: () => _applyGrid(selected, false), child: const Text('현재 창에 설정')),
        FilledButton.tonal(onPressed: () => _applyGrid(selected, true), child: const Text('모든 창에 설정')),
      ]),
    ]));
  }

  void _applyGrid(String value, bool all) {
    final ids = all ? {...c.tabs, if (referenceId != null) referenceId!} : {c.activeId!};
    c.applyGrid(GridPreset.values.byName(value), ids);
    _closePanel();
  }

  Widget _laserPanel() => _details('레이저 설정', Column(children: [
    for (final (key, label, values) in const [
      ('laserSize', '크기', ['작게', '보통', '크게']),
      ('laserFade', '사라지는 속도', ['빠르게', '보통', '느리게']),
    ]) Row(children: [
      Expanded(child: Text(label)),
      for (var i = 0; i < values.length; i++)
        Padding(padding: const EdgeInsets.only(left: 3), child: ChoiceChip(
          label: Text(values[i]), showCheckmark: false, selected: (c.settings[key] ?? 1) == i,
          onSelected: (_) => c.setting(key, i))),
    ]),
    TextButton.icon(icon: const Icon(Icons.palette_outlined), label: const Text('색상'), onPressed: () async {
      final color = await colorPanel(context, c, initial: c.settings['laserColor'] ?? 0xffff312b);
      if (color != null && mounted) c.setting('laserColor', color);
    }),
  ]));

  Widget _details(String title, Widget body, {Widget? action}) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(title, style: Theme.of(context).textTheme.titleSmall)),
        ?action,
        IconButton(tooltip: '닫기', onPressed: _closePanel, icon: const Icon(Icons.close, size: 18)),
      ]),
      body,
    ]),
  );

  Widget _emptyDocumentView()=>Center(child:Row(mainAxisSize:MainAxisSize.min,children:[
    TextButton(onPressed:()=>c.state('documents',false),child:const Text('폴더')),
    const SizedBox(width:12),FilledButton(onPressed:_newDocument,child:const Text('새 노트'))]));
  Future<void> _newDocument() async {
    final input=TextEditingController();var paper=c.settings['defaultPaper'] as String? ?? 'A4';var landscape=paper=='16:9';
    var background = BackgroundKind.blank;
    await panel<void>(context,'파일 만들기',(ctx)=>StatefulBuilder(builder:(context,set)=>Column(children:[
      TextField(controller:input,autofocus:true,decoration:const InputDecoration(labelText:'파일 이름')),
      const SizedBox(height:12),Row(children:[Expanded(child:DropdownButtonFormField<String>(initialValue:paper,items:[for(final p in ['A4','A5','16:9'])DropdownMenuItem(value:p,child:Text(p))],onChanged:(v)=>set((){paper=v!;landscape=paper=='16:9';}))),
        const SizedBox(width:16),IconButton(tooltip:landscape?'가로':'세로',onPressed:()=>set(()=>landscape=!landscape),icon:Icon(landscape?Icons.crop_landscape:Icons.crop_portrait))]),
      const SizedBox(height: 8),
      DropdownButtonFormField<BackgroundKind>(initialValue: background,
        decoration: const InputDecoration(labelText: '용지 배경'),
        items: [for (final kind in BackgroundKind.values)
          DropdownMenuItem(value: kind, child: Text(backgroundNames[kind.index]))],
        onChanged: (value) { if (value != null) set(() => background = value); }),
      const SizedBox(height:12),Align(alignment:Alignment.centerRight,child:FilledButton(onPressed:(){
        var size=switch(paper){'A5'=>const Size(419.53,595.28),'16:9'=>const Size(960,540),_=>const Size(595.28,841.89)};
        if(landscape!=(size.width>size.height))size=Size(size.height,size.width);
        c.addDocument(input.text.trim().isEmpty?'새 노트':input.text.trim(),
          pages: [NotePage(width: size.width, height: size.height, background: background)]);Navigator.pop(ctx);
      },child:const Text('만들기')))])));
    Future<void>.delayed(const Duration(milliseconds:400),input.dispose);
  }
  void _handedness() => panel<void>(context, '조작 방향', (ctx) => Column(children: [
    for (final left in [true, false]) ListTile(
      title: Text(left ? '왼손잡이용' : '오른손잡이용'),
      selected: c.leftHand == left,
      onTap: () { c.setting('leftHand', left); Navigator.pop(ctx); }),
  ]));

  Widget _toolPanel(String name) {
    final tool = InkTool.values.byName(name);
    final pen = tool == InkTool.pen;
    final highlight = tool == InkTool.highlighter;
    final eraser = tool == InkTool.eraser;
    final shape = tool == InkTool.shape;
    final preset = c.currentPreset;
    final favorite = c.presets.any((item) => item.favorite && item.key == preset.key);
    final pressure = c.settings['penPressure'] as int? ?? (c.tool == InkTool.pen ? 0 : 2);
    final theme = Theme.of(context);
    return _details('${toolNames[tool.index]} 설정', Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pen) Wrap(spacing: 3, children: [
          for (final type in WorkspaceController.penTools)
            _chip(type == InkTool.pen ? '볼펜' : type == InkTool.brush ? '붓펜' : toolNames[type.index],
              type == c.tool, () {
                c.setTool(type);
                c.setting('penPressure', type == InkTool.pen ? 0 : 2);
              }),
        ]),
        if (shape) Wrap(spacing: 3, children: [
          for (final (value, label, icon) in const [
            ('line', '직선', Icons.show_chart), ('arrow', '화살표', Icons.arrow_forward),
            ('rectangle', '사각형', Icons.rectangle_outlined), ('square', '정사각형', Icons.crop_square),
            ('circle', '원', Icons.circle_outlined), ('ellipse', '타원', Icons.panorama_fish_eye),
            ('triangle', '삼각형', Icons.change_history), ('star', '별', Icons.star_outline),
            ('polygon', '오각형', Icons.pentagon_outlined), ('hexagon', '육각형', Icons.hexagon_outlined),
          ])
            IconButton(tooltip: label, isSelected: c.shape == value, icon: Icon(icon, size: 19),
              selectedIcon: Icon(icon, size: 19, color: theme.colorScheme.primary),
              onPressed: () => c.setting('shape', value)),
        ]),
        if (pen || highlight)
          _InkSample(tool: c.tool, color: Color(c.color), width: c.width, pressure: pressure,
            opacity: number(c.settings['highlightOpacity'], .34)),
        if (shape) SizedBox(height: 54, child: CustomPaint(painter: _ShapeSample(
          PageObject(kind: 'shape', shape: c.shape, width: 40, height: 40,
            color: c.color, lineWidth: c.width.clamp(1, 8),
            lineStyle: c.settings['shapeStroke'] as String? ?? 'solid',
            fillColor: c.settings['shapeFill'] == 'filled' ? c.color
              : c.settings['shapeFill'] == 'light' ? Color(c.color).withValues(alpha: .22).toARGB32() : null),
        ))),
        if (!eraser) _slider('굵기', c.width, 1, 40, (value) => c.setting('width', value), unit: 'pt'),
        if (highlight) _slider('투명도', (1 - number(c.settings['highlightOpacity'], .34)) * 100,
          0, 100, (value) => c.setting('highlightOpacity', 1 - value / 100), unit: '%'),
        if (!eraser) Wrap(alignment: WrapAlignment.spaceBetween, children: [
          for (final value in [0xff29333d, 0xffffffff, 0xffb75e54, 0xffe1bb55, 0xff7299af, 0xff749782])
            IconButton(
              tooltip: '색상 #${value.toRadixString(16).substring(2)}',
              onPressed: () => c.setting('color', value),
              icon: Container(width: 22, height: 22, decoration: BoxDecoration(shape: BoxShape.circle,
                color: Color(value), border: Border.all(
                  color: c.color == value ? theme.colorScheme.primary : theme.colorScheme.outlineVariant,
                  width: c.color == value ? 2.5 : 1)))),
          IconButton(tooltip: '사용자 지정 색상', onPressed: () async {
            final value = await colorPanel(context, c);
            if (value != null && mounted) c.setting('color', value);
          }, icon: const Icon(Icons.palette_outlined, size: 19)),
        ]),
        if (pen) ...[
          Wrap(spacing: 4, children: [
            _chip('일정하게', pressure == 0, () => c.setting('penPressure', 0)),
            _chip('필압에 따라', pressure != 0, () => c.setting('penPressure', 2)),
            if (pressure != 0)
              for (final (index, label) in ['약하게', '보통', '강하게'].indexed)
                _chip(label, pressure == index + 1, () => c.setting('penPressure', index + 1)),
          ]),
          _option('밑줄 자동 인식', 'autoUnderline'),
        ],
        if (eraser) ...[
          Wrap(spacing: 4, children: [
            for (final (width, label) in const [(2.0, '작게'), (5.0, '보통'), (9.0, '크게')])
              _chip(label, c.width == width, () => c.setting('width', width)),
          ]),
          _option('형광펜만 지우기', 'highlightEraser'),
          _option('지운 뒤 펜으로 복귀', 'returnToPen'),
          TextButton(onPressed: c.locked ? null : _clearInk, child: const Text('현재 페이지 필기 지우기')),
        ],
        if (shape) ...[
          Wrap(spacing: 4, children: [
            for (final (value, label) in const [('none', '채움 없음'), ('light', '연하게'), ('filled', '채움')])
              _chip(label, (c.settings['shapeFill'] ?? 'none') == value, () => c.setting('shapeFill', value)),
          ]),
          Wrap(spacing: 4, children: [
            for (final (value, label) in const [('solid', '실선'), ('dash', '파선'), ('dot', '점선')])
              _chip(label, (c.settings['shapeStroke'] ?? 'solid') == value, () => c.setting('shapeStroke', value)),
          ]),
        ],
      ],
    ), action: eraser ? null : IconButton(
      tooltip: favorite ? '즐겨찾기 해제' : '즐겨찾기 추가',
      icon: Icon(favorite ? Icons.star : Icons.star_outline, size: 20),
      onPressed: () => c.favorite(preset),
    ));
  }

  Widget _chip(String label, bool selected, VoidCallback change) => ChoiceChip(
    label: Text(label, style: const TextStyle(fontSize: 11)), showCheckmark: false,
    visualDensity: VisualDensity.compact, selected: selected, onSelected: (_) => change(),
  );

  Widget _option(String label, String key) => SwitchListTile(
    dense: true, contentPadding: EdgeInsets.zero, title: Text(label),
    value: c.settings[key] as bool? ?? false, onChanged: (value) => c.setting(key, value),
  );

  Widget _slider(String label, double value, double min, double max, ValueChanged<double> change,
      {required String unit}) => Row(children: [
    Text(label),
    Expanded(child: Slider(value: value.clamp(min, max), min: min, max: max,
      divisions: (max - min).round(), onChanged: change)),
    SizedBox(width: 58, child: TextFormField(
      key: ValueKey((label, value)), initialValue: value == value.roundToDouble() ? '${value.round()}' : value.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), ''),
      textAlign: TextAlign.end, style: const TextStyle(fontSize: 12),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(isDense: true, suffixText: unit, contentPadding: const EdgeInsets.all(5)),
      onFieldSubmitted: (text) {
        final entered = double.tryParse(text.replaceAll(',', '.'));
        if (entered != null && entered.isFinite && entered >= min && entered <= max) change(entered);
      },
    )),
  ]);

  Future<void> _clearInk() async {
    final id = c.activeId;
    final page = c.page;
    if (page != null && await confirmDelete(context, '현재 페이지의 필기를 모두 지울까요?') && mounted) {
      c.mutatePage((p) => p.strokes.clear(), documentId: id, pageId: page.id);
    }
  }

  void _menu() => leftPanel<void>(context, 'Align Notes', (ctx) => Column(children: [
    ListTile(leading: const Icon(Icons.folder_outlined), title: const Text('폴더'),
      onTap: () { Navigator.pop(ctx); _closePanel(); c.state('documents', false); }),
    ListTile(leading: const Icon(Icons.description_outlined), title: const Text('문서'),
      onTap: () { Navigator.pop(ctx); _closePanel(); c.state('documents', true); }),
    if (c.inDocuments) ListTile(leading: const Icon(Icons.document_scanner_outlined), title: const Text('글자 인식'),
      onTap: () { Navigator.pop(ctx); _recognizePage(); }),
    if (!c.inDocuments) ListTile(leading: const Icon(Icons.grid_view), title: const Text('폴더 관리'),
      onTap: () { Navigator.pop(ctx); _showPanel('manage'); }),
    ListTile(leading: const Icon(Icons.settings_outlined), title: const Text('설정'),
      onTap: () { Navigator.pop(ctx); _settings(); }),
    ListTile(leading: const Icon(Icons.ios_share), title: const Text('공유 · 내보내기'),
      onTap: () { Navigator.pop(ctx); _export(); }),
    ListTile(leading: const Icon(Icons.save_outlined), title: const Text('지금 저장'),
      onTap: () { c.flush(); Navigator.pop(ctx); }),
  ]));
  void _settings()=>leftPanel<void>(context,'설정',(ctx)=>StatefulBuilder(builder:(context,set)=>Column(children:[
    for (final entry in const {
      'dark': '다크 모드', 'night': '문서 야간 모드',
      'leftHand': '왼손잡이용', 'portraitSideTools': '세로에서도 도구를 옆에 표시',
      'palmRejection': '손바닥 방지', 'smooth': '획 보정', 'dehook': '갈고리 제거',
    }.entries)
      SwitchListTile(title:Text(entry.value),value:entry.key=='smooth'||entry.key=='dehook'||entry.key=='palmRejection'?c.settings[entry.key]!=false:c.settings[entry.key]==true,
        onChanged:(v){c.setting(entry.key,v);set((){});}),
    ListTile(title: const Text('필기 입력'), trailing: DropdownButton<String>(
      value: c.settings['inkInput'] as String? ?? 'auto',
      items: const [
        DropdownMenuItem(value: 'auto', child: Text('자동')),
        DropdownMenuItem(value: 'pen', child: Text('스타일러스')),
        DropdownMenuItem(value: 'touch', child: Text('손가락')),
      ],
      onChanged: (value) { c.setting('inkInput', value); set(() {}); },
    )),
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
    _closePanel();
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
        c.addDocument(file.name, pages: selected).metadata['originalFormat'] = 'PDF';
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
    _closePanel();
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

  Future<void> _insertMemo() async {
    final id = c.activeId;
    final pageId = c.page?.id;
    final text = await askText(context, '메모', label: '내용', multiline: true);
    if (!mounted || id == null || pageId == null || text == null) return;
    c.mutatePage((page) => page.objects.add(PageObject(
      kind: 'memo', annotation: true, x: 28, y: 34, width: 180, height: 85, text: text, fontSize: 14,
    )), documentId: id, pageId: pageId);
  }

  Future<void> _insertFile() async {
    final service = transfer;
    final document = c.active;
    if (service == null || document == null || c.locked) return;
    final files = await FilePicker.pickFiles(
      type: FileType.custom, allowedExtensions: ['pdf', 'pptx', 'txt', 'png', 'jpg', 'jpeg']);
    if (!mounted || files.isEmpty || c.active != document || c.locked) return;
    await run('파일 삽입', () async {
      final bytes = await files.first.readAsBytes();
      if (!mounted || c.active != document || c.locked) return;
      await service.import(files.first.name, bytes, insert: true, target: document);
    });
  }

  Future<void> _insertImage({bool gallery = false, bool camera = false}) async {
    final service = transfer;
    final doc = c.active;
    final page = c.page;
    if (service == null || doc == null || page == null || c.locked) return;
    await run('그림 삽입', () async {
      final Uint8List? bytes;
      if (camera) {
        bytes = await const MethodChannel('align_notes/camera').invokeMethod<Uint8List>('capture');
      } else {
        final files = await FilePicker.pickFiles(
          type: gallery ? FileType.image : FileType.custom,
          allowedExtensions: gallery ? null : ['png', 'jpg', 'jpeg']);
        bytes = files.isEmpty ? null : await files.first.readAsBytes();
      }
      if (!mounted || bytes == null || c.locked) return;
      final object = await service.imageObject(bytes, maxSize: Size(page.width * .75, page.height * .75));
      if (!mounted || c.locked || !identical(c.data.documents[doc.id], doc) ||
          !doc.pages.contains(page)) return;
      object.annotation = true;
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
  void _export() {
    includeGrid = false;
    _showPanel('export');
  }

  Widget _exportPanel() => _details('공유 · 내보내기', Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (c.active case final doc?) ...[
        if (c.gridFor(doc.id) != null) SwitchListTile(
          title: const Text('그리드 포함'), contentPadding: EdgeInsets.zero,
          value: includeGrid, onChanged: (value) => setState(() => includeGrid = value)),
        Wrap(spacing: 4, children: [
          for (final format in ['PDF', 'PDF + 대본', 'PPTX', '대본 TXT'])
            OutlinedButton(onPressed: () => _sendExport(format), child: Text(format)),
          if (doc.metadata['originalText'] is String)
            OutlinedButton(onPressed: () => _sendExport('TXT'), child: const Text('원본 TXT')),
        ]),
        Row(children: [
          OutlinedButton(onPressed: () => _sendExport('PNG'), child: const Text('PNG')),
          const SizedBox(width: 4),
          OutlinedButton(onPressed: () => _sendExport('JPG'), child: const Text('JPG')),
          const Spacer(),
          DropdownButton<double>(value: exportWidth, items: const [
            DropdownMenuItem(value: 1800, child: Text('표준')),
            DropdownMenuItem(value: 3000, child: Text('고화질')),
          ], onChanged: (value) { if (value != null) setState(() => exportWidth = value); }),
        ]),
      ],
      OutlinedButton(onPressed: () => _sendExport('ALIGN'), child: const Text('Align 원본 · 전체 공간')),
    ],
  ));

  Future<void> _sendExport(String format) async {
    final service = transfer, doc = c.active;
    final grid = includeGrid && doc != null ? c.gridFor(doc.id) : null;
    if (service == null || format != 'ALIGN' && doc == null) return;
    _closePanel();
    if (format == 'TXT' && mounted) {
      final approved = await panel<bool>(context, '원본 TXT', (context) => Column(children: [
        const Text('TXT에는 원본 글자만 들어갑니다. 필기는 PDF 또는 Align 원본에 보관할 수 있습니다.'),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('TXT 내보내기')),
      ]));
      if (approved != true || !mounted) return;
    }
    await run('$format 내보내기', () async {
      if (format == 'ALIGN') {
        await service.saveAs('Align Notes.align', await service.exportWorkspace());
        return;
      }
      final document = doc!;
      final title = document.title.replaceFirst(RegExp(r'\.[a-zA-Z0-9]+$'), '');
      switch (format) {
        case 'PDF': await service.saveAs('$title.pdf', await service.exportPdf(document, grid: grid));
        case 'PDF + 대본': await service.saveAs('$title.zip', await service.exportPresentationBundle(document, title, grid: grid));
        case '대본 TXT': await service.saveAs('$title-대본.txt', service.exportScript(document));
        case 'TXT': await service.saveAs('$title.txt', utf8.encode(document.metadata['originalText'] as String));
        case 'PPTX': await service.saveAs('$title.pptx', await service.exportPptx(document, grid: grid));
        case 'PNG':
        case 'JPG':
          if (document.pages.length == 1 && format == 'PNG') {
            await service.saveAs('$title.png', await service.renderPage(document.pages.first, grid: grid, maxWidth: exportWidth));
          } else {
            await service.saveAs('$title-${format.toLowerCase()}.zip',
              await service.exportImages(document, jpeg: format == 'JPG', grid: grid, maxWidth: exportWidth));
          }
      }
    });
  }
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
    if(c.page==null)return;_closePanel();final current=c.page!;var background=current.background,layout=current.layout,all=false,landscape=current.width>current.height,fill=false;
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


class _InkSample extends StatefulWidget {
  const _InkSample({required this.tool, required this.color, required this.width,
    required this.pressure, required this.opacity});
  final InkTool tool;
  final Color color;
  final double width, opacity;
  final int pressure;

  @override
  State<_InkSample> createState() => _InkSampleState();
}

class _InkSampleState extends State<_InkSample> {
  final points = <InkPoint>[];
  int? pointer;

  void _point(PointerEvent event) {
    final pressure = event.pressureMax > event.pressureMin
        ? ((event.pressure - event.pressureMin) / (event.pressureMax - event.pressureMin)).clamp(.05, 1.0)
        : .5;
    points.add(InkPoint(event.localPosition.dx, event.localPosition.dy, pressure,
      event.timeStamp.inMilliseconds, event.tilt));
  }

  @override
  Widget build(BuildContext context) => SizedBox(height: 62, child: Listener(
    behavior: HitTestBehavior.opaque,
    onPointerDown: (event) => setState(() { pointer = event.pointer; points.clear(); _point(event); }),
    onPointerMove: (event) { if (pointer == event.pointer) setState(() => _point(event)); },
    onPointerUp: (event) { if (pointer == event.pointer) pointer = null; },
    onPointerCancel: (event) { if (pointer == event.pointer) pointer = null; },
    child: CustomPaint(painter: _StrokePreview(
      InkStroke(tool: widget.tool, color: widget.color.toARGB32(), width: widget.width,
        pressure: widget.pressure, opacity: widget.opacity, points: List.of(points)),
    )),
  ));
}

class _StrokePreview extends CustomPainter {
  final InkStroke stroke;
  const _StrokePreview(this.stroke);

  @override
  void paint(Canvas canvas, Size size) {
    final paper = Offset.zero & size;
    canvas.clipRRect(RRect.fromRectAndRadius(paper, const Radius.circular(6)));
    canvas.drawRect(paper, Paint()..color = const Color(0xfff1eee6));
    final y = size.height * .77;
    final left = size.width * .13;
    final width = size.width * .74;
    if (stroke.points.isEmpty) {
      stroke.points = [
        for (var i = 0; i <= 28; i++)
          InkPoint(left + width * i / 28, y + (stroke.tool == InkTool.highlighter ? -19 : math.sin(i * .55) * 3),
            .25 + .65 * math.sin(i * math.pi / 28), i * 9, .14 + i * .018),
      ];
      InkPainter.drawStroke(canvas, stroke);
      stroke.points = [];
      final text = TextPainter(
        text: TextSpan(text: '안녕하세요, 282Hz입니다', style: TextStyle(
          fontFamily: 'sans-serif', fontSize: 15,
          color: stroke.tool == InkTool.highlighter ? graphite : Color(stroke.color),
          fontFamilyFallback: const ['Malgun Gothic', 'Noto Sans CJK KR'])),
        textDirection: TextDirection.ltr, maxLines: 1,
      )..layout(maxWidth: size.width);
      text.paint(canvas, Offset((size.width - text.width) / 2, 13));
      text.dispose();
    } else {
      InkPainter.drawStroke(canvas, stroke);
    }
  }

  @override
  bool shouldRepaint(covariant _StrokePreview old) => true;
}

class _ShapeSample extends CustomPainter {
  const _ShapeSample(this.object);
  final PageObject object;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate((size.width - object.width) / 2, (size.height - object.height) / 2);
    InkPainter.drawShape(canvas, object);
  }

  @override
  bool shouldRepaint(covariant _ShapeSample old) => true;
}
