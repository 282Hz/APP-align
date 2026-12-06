import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse, PointerDeviceKind;
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';
import '../../app/theme.dart';
import '../../core/ids.dart';
import '../../models/workspace.dart';
import '../../services/pdf_service.dart';
import '../../services/ocr_service.dart';
import '../../services/transfer_service.dart';
import '../../services/workspace_controller.dart';
import '../../widgets/panels.dart';
import '../../widgets/document_tools.dart';
import '../../widgets/workspace_layout.dart';
import '../document/b_panel.dart';
import '../document/document_view.dart';
import '../document/equation_editor.dart';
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
  String? get category => c.session['toolCategory'] as String?;
  final _toolScroll = ScrollController();
  final _pageScroll = ScrollController();
  final _pageDragging = ValueNotifier(false);
  final _workspaceStack = GlobalKey();
  final _filterRegion = Object();
  ({String id, Rect anchor, double height, bool side, bool left})? _filter;
  double _dockDrag = 0;
  String get _toolGroup => documentToolGroups.any((group) => group.$1 == category) ? category! : 'move';
  String? get _selectedTool => (c.session['documentToolItems'] as Map?)?[c.activeId] as String?;
  static const _escape = SingleActivator(LogicalKeyboardKey.escape);
  String? _edgeEntryGroup;
  bool _edgeEntryFromEnd = false;
  WorkspaceLayout _layout = WorkspaceLayout(Size.zero);
  final mapView = GlobalKey<MindmapViewState>();
  ({String document, Rect icon})? _opening;
  int _openGeneration = 0;
  String folderCategory = 'add';
  bool pagesExpanded = false;
  bool _slideForward = true;
  static const _folderGroups = ['add', 'manage'];
  ({String? document, String? folder, Object? camera, Object? free})? newTabReturn;
  final documentViews = <String, GlobalKey<DocumentViewState>>{};
  bool includeGrid = false, includeInk = true, includeScript = false;
  String exportFormat = 'PDF';
  double exportWidth = 1800;
  String query='',busyLabel='';
  String? openPanel, referenceId;
  Widget? _paperControls;
  bool? _paperReturnToExpandedPages;
  final searchInput=TextEditingController();
  List<({WorkspaceNode node,NotePage? page,String text,Rect? rect})> results=[];
  int searchGeneration=0;
  @override void initState(){super.initState();WidgetsBinding.instance.addObserver(this);c.session['laser']=false;}
  @override void dispose(){WidgetsBinding.instance.removeObserver(this);searchInput.dispose();_toolScroll.dispose();_pageScroll.dispose();_pageDragging.dispose();super.dispose();}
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
    builder: (context, _) {
      if (c.inDocuments) newTabReturn = null;
      return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_filter != null) {
          _closeFilter();
        } else if (openPanel != null) {
          if (pagesExpanded) {
            setState(() => pagesExpanded = false);
          } else {
            _closePanel();
          }
        } else if (searching) {
          if (FocusScope.of(context).hasFocus && MediaQuery.viewInsetsOf(context).bottom > 0) {
            FocusManager.instance.primaryFocus?.unfocus();
          } else {
            _toggleSearch();
          }
        } else if (c.inlineText != null) {
          c.commitInlineText?.call();
        } else if (immersive || presenting) {
          if (presenting) c.state('laser', false);
          setState(() { immersive = false; presenting = false; });
        } else if (newTabReturn != null) {
          _cancelNewTab();
        } else if (c.inDocuments || c.folderId != null) {
          if (!c.inDocuments || !c.clearDocumentSelection()) _openFolders(root: true);
        } else {
          _confirmExit();
        }
      },
      child: Scaffold(body: SafeArea(child: LayoutBuilder(builder: (context, viewport) {
        final media = MediaQuery.sizeOf(context);
        _layout = WorkspaceLayout(Size(viewport.maxWidth,
          math.min(media.height, viewport.maxHeight + MediaQuery.viewInsetsOf(context).bottom)),
          toolSize: number(c.settings['toolSize'], 48), textScale: MediaQuery.textScalerOf(context).scale(14) / 14);
        final name = openPanel;
        final side = MediaQuery.orientationOf(context) == Orientation.landscape ||
            c.settings['portraitSideTools'] == true && viewport.maxWidth >= 480;
        final left = c.leftHand;
        final documentPanel = c.inDocuments && (name == 'tools' || name == 'manage' || name == 'script');
        final stack = Stack(key: _workspaceStack, children: [
          Column(children: [
            if (!presenting && !immersive) _header(),
            if (!presenting && !immersive) _tabs(),
            if (c.saveError != null && !immersive)
              MaterialBanner(content: Text(c.saveError!), actions: [
                TextButton(onPressed: c.flush, child: const Text('다시 저장')),
              ]),
            Expanded(child: LayoutBuilder(builder: (context, box) {
              final tools = !presenting && !searching && !immersive;
              final document = c.inDocuments;
              final inset = document ? 176.0 : _layout.rail + _layout.edge * 2;
              final fitVisible = document ? _documentCanFit : c.data.nodes.isNotEmpty;
              return ColoredBox(color: document ? context.toolBackground : Colors.transparent, child: Stack(children: [
                if (document && _opening?.document == c.activeId)
                  Positioned.fill(child: IgnorePointer(child: MindmapView(key: mapView, controller: c))),
                Positioned.fill(
                  key: const ValueKey('workspace-content'),
                  left: tools && c.inDocuments && side && left ? inset : 0,
                  right: tools && c.inDocuments && side && !left ? inset : 0,
                  child: presenting && c.active != null
                      ? PresentationView(controller: c, pdf: widget.pdf, onExit: () {
                          c.state('laser', false);
                          setState(() => presenting = false);
                        })
                      : searching ? _searchResults()
                      : document ? _documents(bottomOverlay: tools && !side ? 144 : 0)
                      : MindmapView(key: mapView, controller: c,
                          onOpenDocument: (id, icon) => _openFromMap(id, icon,
                            box.maxWidth - (side ? inset : 0))),
                ),
                if (tools) ...[
                  Positioned(
                    key: const ValueKey('mini-b'),
                    left: !side || left ? (document ? 0 : _layout.edge) : null,
                    right: !side || !left ? (document ? 0 : _layout.edge) : null,
                    top: side ? 8 : null,
                    bottom: document ? 0 : _layout.edge,
                    width: side ? (document ? inset - 8 : _layout.rail) : null,
                    child: Offstage(offstage: name != null,
                      child: document ? _documentDock(side) : _folderRail(side)),
                  ),
                  if (name == null && fitVisible && MediaQuery.viewInsetsOf(context).bottom == 0)
                    Positioned(
                      left: left ? (side ? inset : _layout.edge + 4) : null,
                      right: !left ? (side ? inset : _layout.edge + 4) : null,
                      bottom: side ? (_layout.tablet ? 24 : 16) : math.min(document ? 150 : _layout.fitBottom, box.maxHeight * .65),
                      child: _fitButton(document),
                    ),
                ],
                if (!presenting && !immersive)
                  Positioned.fill(child: FigureLayer(controller: c, pdf: widget.pdf)),
                if (c.data.documents.containsKey(referenceId))
                  ReferenceWindow(key: ValueKey(referenceId), viewport: box.biggest,
                    controller: c, pdf: widget.pdf, documentId: referenceId!,
                    hidden: presenting || immersive, onClose: () => setState(() => referenceId = null)),
                if (immersive) Positioned(
                  left: left ? 12 : null, right: left ? null : 12, bottom: 12,
                  child: FilledButton.tonalIcon(
                    style: tonalActionStyle(context),
                    onPressed: () => setState(() => immersive = false),
                    icon: const Icon(Icons.fullscreen_exit, size: 18), label: const Text('확대 해제')),
                ),
              ]));
            })),
          ]),
            if (!presenting && !searching && !immersive && documentPanel)
              Positioned.fill(child: DocumentToolPanel(
                key: ValueKey((name, c.activeId)), side: side, left: left, expanded: pagesExpanded,
                onResize: (value) {
                  _closeFilter();
                  setState(() => pagesExpanded = value);
                },
                onClose: _closePanel,
                scroll: name == 'tools' ? _toolScroll : _pageScroll,
                dragging: _pageDragging,
                filters: name == 'tools' ? _filterStrip(false, popupSide: side) : null,
                child: name == 'tools' ? _toolGrid(side) : _panelContents(name!, viewport.biggest),
              )),
            if (!presenting && !searching && !immersive && name != null && !documentPanel)
              Positioned.fill(child: BigBOverlay(
                key: ValueKey(name),
                side: side, left: left, onClose: _closePanel,
                minHeight: side && !_layout.tablet ? viewport.maxHeight : 0,
                width: _panelWidth(name, viewport.maxWidth, side),
                expanded: pagesExpanded,
                autofocus: !c.inlineFormatting,
                onExpand: name == 'manage' && c.inDocuments ? () => setState(() => pagesExpanded = true) : null,
                child: _panelContents(name, viewport.biggest),
              )),
            if (_filter != null && !presenting && !immersive && c.inDocuments)
              _filterPopup(viewport.biggest),
            if (busy) Positioned.fill(child: AbsorbPointer(child: ColoredBox(
              color: Colors.black26, child: Center(child: Card(child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const CircularProgressIndicator(), const SizedBox(height: 16), Text(busyLabel),
                ]),
              ))),
            ))),
        ]);
        return CallbackShortcuts(
          bindings: {if (_filter != null || name != null) _escape: () {
            if (_filter != null) {
              _closeFilter();
            } else if (pagesExpanded) {
              setState(() => pagesExpanded = false);
            } else {
              _closePanel();
            }
          }},
          child: Focus(autofocus: true, child: stack),
        );
      }))),
    );},
  );

  bool _confirmingExit = false;

  Future<void> _confirmExit() async {
    if (_confirmingExit) return;
    _confirmingExit = true;
    try {
      final approved = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: const Text('앱을 종료할까요?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('종료')),
        ],
      ));
      if (approved != true || !mounted) return;
      await c.flush();
      if (mounted && c.saveError == null) await SystemNavigator.pop();
    } finally {
      _confirmingExit = false;
    }
  }

  void _toggleSearch() {
    setState(() { searching = !searching; openPanel = null; pagesExpanded = false; });
    if (!searching) { searchGeneration++; query = ''; searchInput.clear(); }
  }

  Widget _header() {
    final theme = Theme.of(context);
    final style = TextStyle(fontSize: _layout.pathFont, color: theme.colorScheme.onSurface);
    Widget action(String label, IconData icon, VoidCallback? callback) => IconButton(
      tooltip: label, iconSize: _layout.headerIcon, onPressed: callback,
      constraints: BoxConstraints.tightFor(width: _layout.hit, height: _layout.hit),
      icon: Icon(icon),
    );
    return Material(color: theme.colorScheme.surface, child: SizedBox(height: _layout.header,
      child: Row(children: [
        Expanded(child: Padding(padding: const EdgeInsets.only(left: 12), child: searching ?
          TextField(controller: searchInput, autofocus: true, style: style, onChanged: _search,
            decoration: InputDecoration(hintText: '검색', hintStyle: style, filled: false,
              isCollapsed: true, contentPadding: EdgeInsets.zero, border: InputBorder.none)) :
          _breadcrumb(style))),
        action('실행 취소', Icons.undo, c.inDocuments
          ? (c.canUndo ? c.undo : null) : (c.canUndoMap ? c.undoMap : null)),
        action('다시 실행', Icons.redo, c.inDocuments
          ? (c.canRedo ? c.redo : null) : (c.canRedoMap ? c.redoMap : null)),
        action(searching ? '검색 종료' : '검색', searching ? Icons.close : Icons.search, _toggleSearch),
        action('공유', Icons.ios_share, _export),
        action('설정', Icons.settings_outlined, _settings),
      ]),
    ));
  }

  Widget _breadcrumb(TextStyle style) {
    final folders = <WorkspaceNode>[];
    var id = c.inDocuments ? c.data.nodes.where((n) => n.documentId == c.activeId).firstOrNull?.parentId : c.folderId;
    final seen = <String>{};
    while (id != null && seen.add(id)) {
      final node = c.node(id);
      if (node == null) break;
      folders.insert(0, node);
      id = node.parentId;
    }
    return Align(alignment: Alignment.centerLeft, child: SingleChildScrollView(
      scrollDirection: Axis.horizontal, reverse: true, child: Row(mainAxisSize: MainAxisSize.min, children: [
        InkWell(onTap: () => _openFolders(root: true), child: Text('전체', style: style)),
        for (final (index, folder) in folders.indexed) ...[
          const Icon(Icons.chevron_right, size: 14),
          InkWell(onTap: () { _closePanel(); c.focusFolder(folder.id); },
            child: Text(folder.name, style: style.copyWith(
              fontWeight: index == folders.length - 1 ? FontWeight.w700 : FontWeight.w400))),
        ],
      ]),
    ));
  }

  void _openFolders({bool root = false}) {
    _openGeneration++;
    _opening = null;
    c.commitInlineText?.call();
    setState(() { openPanel = null; pagesExpanded = false; newTabReturn = null; });
    if (root) {
      c.focusFolder(null);
    } else {
      c.state('documents', false);
    }
  }

  void _startNewTab() {
    if (newTabReturn != null) return;
    setState(() {
      newTabReturn = (document: c.inDocuments ? c.activeId : null,
        folder: c.folderId, camera: c.session['camera'], free: c.session['freeExplore']);
      openPanel = null;
      pagesExpanded = false;
    });
    c.focusFolder(null);
  }

  void _cancelNewTab() {
    final previous = newTabReturn;
    if (previous == null) return;
    setState(() => newTabReturn = null);
    c.session.addAll({'folder': previous.folder, 'camera': previous.camera, 'freeExplore': previous.free});
    if (previous.document != null && c.tabs.contains(previous.document)) {
      c.openDocument(previous.document!);
    } else {
      c.changed();
    }
  }

  Widget _tabs() {
    final scheme = Theme.of(context).colorScheme;
    Widget frame(Widget child, {required bool active, bool candidate = false}) => DecoratedBox(
      decoration: BoxDecoration(
        color: active ? scheme.surface : scheme.surface.withValues(alpha: .64),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(7)),
        border: Border(bottom: BorderSide(
          color: active || candidate ? alignGold : scheme.outlineVariant, width: active ? 2 : 1)),
      ),
      child: child,
    );
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => referenceId != null && details.data == 'reference:$referenceId',
      onAcceptWithDetails: (_) {
        final id = referenceId;
        if (id == null) return;
        setState(() => referenceId = null);
        c.openDocument(id);
      },
      builder: (context, _, _) => SizedBox(height: _layout.tabs, child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 3, 8, 0),
        child: Row(children: [
          frame(IconButton(tooltip: '폴더 홈', onPressed: _openFolders,
            padding: EdgeInsets.zero,
            constraints: BoxConstraints.tightFor(width: _layout.tabs - 2, height: _layout.tabs - 3),
            icon: Icon(Icons.folder_outlined, size: _layout.headerIcon)),
            active: !c.inDocuments && newTabReturn == null),
          const SizedBox(width: 4),
          Flexible(child: ListView(shrinkWrap: true, scrollDirection: Axis.horizontal, children: [
            for (final id in c.tabs)
              Padding(key: ValueKey(('document-tab', id)), padding: const EdgeInsets.only(right: 4), child: DragTarget<String>(
                onWillAcceptWithDetails: (details) => details.data != id && c.tabs.contains(details.data),
                onAcceptWithDetails: (details) => c.reorderTab(details.data, id),
                builder: (context, candidates, _) => LongPressDraggable<String>(
                  delay: Duration(milliseconds: Theme.of(context).platform == TargetPlatform.windows ? 0 : 400),
                  data: id,
                  dragAnchorStrategy: pointerDragAnchorStrategy,
                  feedback: Material(color: alignGold, borderRadius: BorderRadius.circular(8),
                    child: Padding(padding: const EdgeInsets.all(12), child: Text(c.data.documents[id]!.title))),
                  child: frame(InkWell(
                    onTap: () { _closePanel(); c.openDocument(id); },
                    onSecondaryTap: () => _renameDocument(id),
                    child: Container(constraints: const BoxConstraints(minWidth: 102, maxWidth: 180),
                      padding: const EdgeInsets.only(left: 8),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.description_outlined, size: 16), const SizedBox(width: 5),
                        Flexible(child: Text(c.data.documents[id]!.title, maxLines: 1,
                          overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: _layout.tablet ? 14 : 12))),
                        IconButton(tooltip: '탭 닫기', onPressed: () { _closePanel(); c.closeDocument(id); },
                          constraints: const BoxConstraints.tightFor(width: 34, height: 34),
                          padding: EdgeInsets.zero, icon: const Icon(Icons.close, size: 16)),
                      ]),
                    ),
                  ), active: c.inDocuments && c.activeId == id, candidate: candidates.isNotEmpty),
                ),
              )),
          ])),
          if (newTabReturn != null)
            frame(Row(children: [
              const Padding(padding: EdgeInsets.only(left: 10), child: Text('새 탭')),
              IconButton(tooltip: '새 탭 닫기', onPressed: _cancelNewTab, icon: const Icon(Icons.close, size: 16)),
            ]), active: true)
          else
            IconButton(tooltip: '탭 추가', onPressed: _startNewTab, icon: const Icon(Icons.add, size: 20)),
        ]),
      )),
    );
  }

  bool get _documentCanFit {
    final matrix = (c.session['zoom'] as Map?)?[c.activeId] as List?;
    if (matrix == null || matrix.length != 16) return false;
    return ((matrix[0] as num) - 1).abs() > .01 || (matrix[12] as num).abs() > 2;
  }

  Widget _fitButton(bool document) {
    final scheme = Theme.of(context).colorScheme;
    return _ViewButtonPress(child: Material(
      color: scheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(_layout.tablet ? 12 : 10),
        side: BorderSide(color: scheme.outline)),
      child: IconButton(
        tooltip: document ? '너비 맞춤' : '전체 보기',
        constraints: BoxConstraints.tightFor(width: _layout.fit, height: _layout.fit),
        icon: Icon(Icons.fit_screen_outlined, size: _layout.tablet ? 30 : 26),
        onPressed: document
          ? () => documentViews[c.activeId]?.currentState?.fitWidth()
          : () => mapView.currentState?.fitAll(),
      ),
    ));
  }

  Future<void> _renameDocument(String id) async {
    final node = c.data.nodes.where((node) => node.documentId == id).firstOrNull;
    if (node == null) return;
    final name = await askText(context, '이름 변경', value: node.name);
    if (mounted && name != null) c.renameNode(node, name);
  }

  Future<void> _openFromMap(String id, Rect icon, double viewportWidth) async {
    final doc = c.data.documents[id];
    if (doc == null || doc.pages.isEmpty) return;
    final division = ++_openGeneration;
    final folder = c.folderId;
    final page = doc.pages[c.pageIndex(id)];
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    var animate = !reducedMotion;
    if (animate && page.source != null && widget.pdf != null) {
      final width = DocumentView.pageWidth(viewportWidth, _layout.tablet) *
        (page.quarterTurns.isOdd ? page.width / page.height : 1) *
        MediaQuery.devicePixelRatioOf(context);
      try {
        final bytes = await widget.pdf!.render(page, width: width);
        if (!mounted || _openGeneration != division || c.inDocuments || c.folderId != folder) return;
        if (bytes != null) {
          await precacheImage(MemoryImage(bytes), context);
        } else {
          animate = false;
        }
      } catch (_) {
        animate = false;
      }
    }
    if (!mounted || _openGeneration != division || c.inDocuments || c.folderId != folder) return;
    _opening = animate ? (document: id, icon: icon) : null;
    c.openDocument(id);
  }

  Widget _documents({required double bottomOverlay}){
    final split=c.session['split'] as String?;
    final storedPair=List<String>.from(c.session['splitPair']??[]);
    final hasSplit=storedPair.length==2&&storedPair.every(c.data.documents.containsKey);
    documentViews.removeWhere((id, _) => !c.tabs.contains(id) && !storedPair.contains(id));
    Widget pane(String id) => DocumentView(
      key: documentViews.putIfAbsent(id, GlobalKey<DocumentViewState>.new),
      controller: c, pdf: widget.pdf, documentId: id, bottomOverlay: bottomOverlay,
      openingOrigin: _opening?.document == id ? _opening?.icon : null,
      onOpeningComplete: () {
        if (mounted && _opening?.document == id) setState(() => _opening = null);
      },
    );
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
  bool? _returnToTools;
  void _closePanel() {
    _closeFilter();
    setState(() {
      final returnToPages = openPanel == 'paper' ? _paperReturnToExpandedPages : null;
      final returnToTools = openPanel == 'manage' || openPanel == 'script' ? _returnToTools : null;
      openPanel = returnToPages != null ? 'manage' : returnToTools != null ? 'tools' : null;
      pagesExpanded = returnToPages ?? returnToTools ?? false;
      if (returnToPages == null) _returnToTools = null;
      _paperControls = null;
      _paperReturnToExpandedPages = null;
    });
  }

  void _showPanel(String name) {
    _closeFilter();
    setState(() {
      if (name == 'manage' || name == 'script') _returnToTools = openPanel == 'tools' ? pagesExpanded : null;
      openPanel = name;
      if (_returnToTools == null || name == 'tools') pagesExpanded = false;
    });
  }

  void _browseDocumentGroup(String group) {
    _closeFilter();
    c.state('toolCategory', group);
  }

  void _selectGroup(String group) {
    _closeFilter();
    c.state('toolCategory', group);
    switch (group) {
      case 'move': _selectTool(InkTool.hand);
      case 'text': if (!c.locked) _selectTool(InkTool.text);
      case 'ink':
        if (!c.locked && !c.laser && ![InkTool.pen, InkTool.eraser, InkTool.highlighter].contains(c.toolGroup(c.tool))) {
          _selectTool(c.lastTool(InkTool.pen));
        }
    }
  }

  void _selectDocumentItem(String group, String item, VoidCallback? action) {
    _closeFilter();
    if (c.activeId case final id?) {
      final choices = c.session['documentToolItems'] ??= <String, String>{};
      choices[id] = item;
    }
    c.state('toolCategory', group);
    action?.call();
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

  String? _neighborFolder(int direction) {
    final index = _folderGroups.indexOf(folderCategory) + direction;
    return index < 0 ? null : _folderGroups.elementAtOrNull(index);
  }

  void _browseFolder(int direction) {
    final next = _neighborFolder(direction);
    if (next == null) return;
    setState(() {
      _slideForward = direction > 0;
      _edgeEntryGroup = next;
      _edgeEntryFromEnd = direction < 0;
      folderCategory = next;
    });
  }

  List<Widget> _folderTools(double size, String group) => group == 'add' ? [
    _miniButton('새 폴더', Icons.create_new_folder_outlined, size, () => folderEditor(context, c)),
    _miniButton('새 파일', Icons.note_add_outlined, size, _newDocument),
    _miniButton('불러오기', Icons.file_open_outlined, size, _import),
  ] : [
    _miniButton('폴더 관리', Icons.grid_view, size, () => _showPanel('manage')),
    Builder(builder: (context) => _miniButton('정렬', Icons.sort, size, () => _folderSort(context))),
  ];

  Widget _slideToolStrip(Widget child, {required bool side}) => AnimatedSwitcher(
    duration: const Duration(milliseconds: 175),
    layoutBuilder: (current, previous) => Stack(alignment: side ? Alignment.topCenter : Alignment.center,
      children: [...previous, ?current]),
    transitionBuilder: (child, animation) {
      final offset = _slideForward ? .20 : -.20;
      return ClipRect(child: SlideTransition(
        position: Tween(begin: side ? Offset(0, offset) : Offset(offset, 0), end: Offset.zero)
          .animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
        child: FadeTransition(opacity: animation, child: child),
      ));
    },
    child: child,
  );

  Widget _folderRail(bool side) {
    final primary = <Widget>[
      for (final (key, label) in const [('add', '추가'), ('manage', '관리')])
          _miniButton(label, null, _layout.primary, () => setState(() {
            _edgeEntryGroup = null;
            _slideForward = _folderGroups.indexOf(key) >= _folderGroups.indexOf(folderCategory);
            folderCategory = key;
          }), selected: folderCategory == key, fillWidth: true)
    ];
    final size = _layout.secondary;
    final group = folderCategory;
    final secondary = _folderTools(size, folderCategory);
    Widget cell(Widget button) => SizedBox(width: _layout.cell, child: Center(child: button));
    Widget? edgeTool(int direction) {
      final adjacent = _neighborFolder(direction);
      if (adjacent == null) return null;
      final tools = _folderTools(size, adjacent);
      if (tools.isEmpty) return null;
      final button = direction > 0 ? tools.first : tools.last;
      return side ? button : cell(button);
    }
    final scheme = Theme.of(context).colorScheme;
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(_layout.radius),
      side: BorderSide(color: scheme.outline));
    Widget surface(String key, Widget child) => Material(key: ValueKey(key), color: scheme.surface,
      shape: shape, clipBehavior: Clip.antiAlias, child: child);
    if (side) {
      final main = surface('primary-rail', SizedBox(width: _layout.cell,
        child: SingleChildScrollView(child: Column(children: primary))));
      final sub = surface('secondary-rail', SizedBox(width: _layout.cell,
        child: _slideToolStrip(_HorizontalToolStrip(
          key: ValueKey(folderCategory),
          storageKey: PageStorageKey(('vertical-folder-tools', folderCategory)),
          axis: Axis.vertical, onEdge: (direction) => _browseFolder(direction),
          contentWidth: size * secondary.length, children: secondary,
          edgeTool: edgeTool, cellExtent: size,
          edgeEntry: _edgeEntryGroup == group, entryFromEnd: _edgeEntryFromEnd,
        ), side: true)));
      final tracks = <Widget>[
        main,
        if (secondary.isNotEmpty) ...[SizedBox(width: _layout.gap), sub],
      ];
      return Row(mainAxisAlignment: MainAxisAlignment.start,
        crossAxisAlignment: _layout.tablet ? CrossAxisAlignment.stretch : CrossAxisAlignment.start,
        textDirection: c.leftHand ? TextDirection.ltr : TextDirection.rtl, children: tracks);
    }
    return Align(alignment: c.leftHand ? Alignment.bottomLeft : Alignment.bottomRight,
      child: LayoutBuilder(builder: (context, box) {
        final width = math.min(box.maxWidth, _layout.cell * 3);
        return SizedBox(width: width, child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (secondary.isNotEmpty) ...[
            surface('secondary-dock', SizedBox(width: double.infinity, height: size,
              child: _slideToolStrip(ScrollConfiguration(
                key: ValueKey(group),
                behavior: const MaterialScrollBehavior().copyWith(scrollbars: false,
                  dragDevices: {PointerDeviceKind.touch, PointerDeviceKind.mouse, PointerDeviceKind.trackpad}),
                child: _HorizontalToolStrip(
                  key: ValueKey(('horizontal-folder-tools', group)),
                  storageKey: PageStorageKey(('sub-tools', group)),
                  contentWidth: _layout.cell * secondary.length,
                  onEdge: (direction) => _browseFolder(direction),
                  children: secondary.map(cell).toList(),
                  edgeTool: edgeTool, cellExtent: _layout.cell,
                  edgeEntry: _edgeEntryGroup == group, entryFromEnd: _edgeEntryFromEnd,
                ),
              ), side: false))),
            SizedBox(height: _layout.gap),
          ],
          surface('primary-dock', Row(key: const ValueKey('main-tools'),
            children: [for (final button in primary) Expanded(child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1.5), child: button))])),
        ]));
      }),
    );
  }

  Future<void> _folderSort(BuildContext buttonContext) async {
    final box = buttonContext.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final choice = await contextMenu<String>(context,
      box.localToGlobal(Offset(box.size.width / 2, 0)), const [
      PopupMenuItem(value: 'free', child: Text('자유')),
      PopupMenuItem(value: 'name', child: Text('이름순')),
      PopupMenuItem(value: 'created', child: Text('생성순')),
      PopupMenuItem(value: 'modified', child: Text('수정순')),
    ]);
    if (!mounted || choice == null) return;
    c.state('sort', choice);
    _showPanel('manage');
  }

  Map<String, List<DocumentToolChoice>> _documentChoices() => {
    for (final (group, label) in documentToolGroups)
      group: [DocumentToolChoice(group, label, null, () => _selectGroup(group), selected: _toolGroup == group),
        ..._documentItems(group)],
  };

  List<DocumentToolChoice> _documentItems(String group) {
    DocumentToolChoice item(String id, String label, IconData? icon, {VoidCallback? action,
        bool enabled = true, bool? selected, String? glyph}) => DocumentToolChoice(id, label, icon,
      enabled ? () => _selectDocumentItem(group, id, action) : null,
      selected: selected ?? _selectedTool == id, glyph: glyph);
    final unlocked = !c.locked;
    return switch (group) {
      'move' => [item('selection', '선택', Icons.select_all, enabled: unlocked,
        action: () => _selectTool(c.tool == InkTool.rectangleSelect ? c.tool : InkTool.lasso))],
      'text' => [
        for (final (id, label, icon) in const [
          ('font', '글꼴', Icons.font_download_outlined), ('size', '크기', Icons.format_size),
          ('color', '색상', Icons.format_color_text), ('format', '서식', Icons.format_bold),
          ('align', '정렬', Icons.format_align_left), ('paragraph', '줄 간격', Icons.format_line_spacing),
          ('list', '목록', Icons.format_list_bulleted), ('ocr', '글자 인식', Icons.document_scanner_outlined),
        ]) item('text-$id', label, icon, enabled: unlocked, action: () {
          if (c.tool != InkTool.text) _selectTool(InkTool.text);
        }),
      ],
      'ink' => [
        item('pen', '펜', _penIcon(c.lastTool(InkTool.pen)), enabled: unlocked, action: () => _inkTool(InkTool.pen)),
        item('highlighter', '형광펜', Icons.border_color_outlined, enabled: unlocked, action: () => _inkTool(InkTool.highlighter)),
        item('laser', '레이저', Icons.wb_sunny_outlined, selected: c.laser, action: () => c.state('laser', true)),
        item('eraser', '지우개', Icons.auto_fix_normal, enabled: unlocked, action: () => _inkTool(InkTool.eraser)),
      ],
      'insert' => [
        item('memo', '메모', Icons.sticky_note_2_outlined, enabled: unlocked, action: _insertMemo),
        item('shape', '도형', Icons.category_outlined, enabled: unlocked, action: () => _inkTool(InkTool.shape)),
        item('equation', '수식', null, enabled: unlocked, action: _insertEquation, glyph: 'f(x)'),
        item('import', '가져오기', Icons.file_open_outlined, enabled: unlocked),
      ],
      'edit' => [
        item('pages', '페이지', Icons.dashboard_outlined, action: () => _showPanel('manage')),
        item('paper', '용지', Icons.description_outlined, enabled: unlocked),
      ],
      'view' => [
        item('screen', '화면', Icons.fullscreen),
        item('grid', '그리드', Icons.grid_on),
        item('presentation', '발표', Icons.slideshow),
        item('lock', c.locked ? '잠금 해제' : '잠금', c.locked ? Icons.lock : Icons.lock_open,
          selected: c.locked, action: () => c.state('locked', !c.locked)),
      ],
      _ => const [],
    };
  }

  Widget _documentDock(bool side) {
    final strip = DocumentToolStrip(groups: _documentChoices(), group: _toolGroup,
      axis: side ? Axis.vertical : Axis.horizontal, selected: _selectedTool,
      onBrowse: _browseDocumentGroup);
    void open() => _showPanel('tools');
    final grip = Semantics(button: true, child: Tooltip(message: '전체 도구',
      child: InkWell(key: const ValueKey('open-document-tools'), onTap: open, child: SizedBox(height: 18,
        width: double.infinity, child: Center(child: toolPanelGrip(context))))));
    final filters = _filterStrip(side);
    final dock = GestureDetector(
      onVerticalDragStart: side ? null : (_) => _dockDrag = 0,
      onVerticalDragUpdate: side ? null : (event) => _dockDrag += event.delta.dy,
      onVerticalDragEnd: side ? null : (event) {
        if (_dockDrag < -25 || (event.primaryVelocity ?? 0) < -100) open();
      },
      onHorizontalDragStart: !side ? null : (_) => _dockDrag = 0,
      onHorizontalDragUpdate: !side ? null : (event) => _dockDrag += event.delta.dx,
      onHorizontalDragEnd: !side ? null : (event) {
        final direction = c.leftHand ? 1 : -1;
        if (_dockDrag * direction > 25 || (event.primaryVelocity ?? 0) * direction > 100) open();
      },
      child: Material(color: context.toolStrip, child: Container(
        key: const ValueKey('document-tool-dock'),
        decoration: BoxDecoration(border: side
          ? Border.symmetric(vertical: BorderSide(color: context.toolLine))
          : Border(top: BorderSide(color: context.toolLine))),
        height: side ? null : 92,
        width: side ? 76 : double.infinity,
        child: Column(children: [
          grip,
          if (side) Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: strip))
          else SizedBox(height: 56, child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12), child: strip)),
        ]),
      )),
    );
    return TextFieldTapRegion(child: side
      ? Row(textDirection: c.leftHand ? TextDirection.ltr : TextDirection.rtl,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [dock, const SizedBox(width: 4), Expanded(child: filters ?? const SizedBox.shrink())])
      : Column(mainAxisSize: MainAxisSize.min, children: [
        if (filters != null) Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 10), child: filters),
        dock,
      ]));
  }

  Widget _toolGrid(bool side) => Column(children: [
    SizedBox(height: 38, child: Align(alignment: Alignment.centerRight, child: Padding(
      padding: const EdgeInsets.only(right: 12),
      child: IconButton(tooltip: '닫기', onPressed: _closePanel, padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 30, height: 32),
        style: IconButton.styleFrom(minimumSize: const Size(30, 32),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap, padding: EdgeInsets.zero),
        icon: const Icon(Icons.close, size: 19)),
    ))),
    Expanded(child: LayoutBuilder(builder: (context, area) => DocumentToolGrid(
      groups: _documentChoices(), columns: side && area.maxWidth >= 560 ? 2 : 1, scroll: _toolScroll,
    ))),
  ]);

  Widget? _filterStrip(bool side, {bool? popupSide}) {
    final id = _selectedTool;
    if (id == null || !_documentItems(_toolGroup).any((item) => item.id == id)) return null;
    Widget action(String title, IconData icon, VoidCallback? callback, {bool selected = false}) =>
      ToolFilter(label: title, icon: icon, onTap: callback, selected: selected);
    Widget option(String key, String title, IconData icon, {Color? color}) => Builder(builder: (anchor) =>
      ToolFilter(label: title, icon: icon, selected: _filter?.id == key, tint: color,
        onTap: () => _toggleFilter(key, anchor, popupSide ?? side)));
    String numberLabel(Object? value, double fallback) {
      final n = number(value, fallback);
      return n == n.roundToDouble() ? n.toStringAsFixed(0) : n.toStringAsFixed(1);
    }

    final shape = _shapeTypes.firstWhere((entry) => entry.$1 == c.shape, orElse: () => _shapeTypes.first);
    final width = numberLabel(c.width, 2);
    final options = switch (id) {
      'selection' => [
        action('올가미', Icons.gesture, () => _selectTool(InkTool.lasso), selected: c.tool == InkTool.lasso),
        action('사각 선택', Icons.select_all, () => _selectTool(InkTool.rectangleSelect), selected: c.tool == InkTool.rectangleSelect),
        action('부분 포함', Icons.select_all, () => c.setting('includePartialSelection', c.settings['includePartialSelection'] == false),
          selected: c.settings['includePartialSelection'] != false),
      ],
      'text-font' => [option(id, (c.textValue('fontFamily') as String?) ?? '시스템 기본', Icons.font_download_outlined)],
      'text-size' => [option(id, '${numberLabel(c.textValue('textSize'), 18)} pt', Icons.format_size)],
      'text-color' => [option(id, '글자색', Icons.format_color_text, color: Color(c.textValue('textColor') as int? ?? c.color))],
      'text-align' => [
        for (final (value, label, icon) in const [
          ('left', '왼쪽', Icons.format_align_left), ('center', '가운데', Icons.format_align_center),
          ('right', '오른쪽', Icons.format_align_right),
        ]) action(label, icon, () => c.textSetting('textAlign', value),
          selected: (c.textValue('textAlign') ?? 'left') == value),
      ],
      'text-paragraph' => [
        for (final (value, label) in const [(1.15, '좁게'), (1.35, '보통'), (1.6, '넓게')])
          action(label, Icons.format_line_spacing, () => c.textSetting('textLineHeight', value),
            selected: number(c.textValue('textLineHeight'), 1.35) == value),
      ],
      'text-format' => [
        for (final (key, label, icon) in const [
          ('textBold', '굵게', Icons.format_bold), ('textItalic', '기울임', Icons.format_italic),
          ('textUnderline', '밑줄', Icons.format_underlined), ('textStrike', '취소선', Icons.format_strikethrough),
        ]) action(label, icon, () => c.toggleTextSetting(key), selected: c.textValue(key) == true),
      ],
      'text-list' => [
        for (final (key, label, icon) in const [
          ('bullet', '글머리', Icons.format_list_bulleted), ('number', '번호', Icons.format_list_numbered),
          ('check', '체크리스트', Icons.checklist), ('indent', '들여쓰기', Icons.format_indent_increase),
        ]) action(label, icon, c.inlineText == null ? null : () {
          c.inlineText?.toggleLinePrefix(key);
          c.changed(save: false);
        }, selected: c.inlineText?.hasLinePrefix(key) ?? false),
      ],
      'text-ocr' => [action('인식 실행', Icons.document_scanner_outlined, _recognizePage)],
      'pen' || 'highlighter' || 'shape' => [
        if (id == 'pen') option('pen-type', c.tool == InkTool.pen ? '볼펜' : toolNames[c.tool.index], _penIcon(c.tool)),
        if (id == 'shape') ...[
          option('shape-type', shape.$2, shape.$3),
          if (_canStamp) option('shape-size', '크기 ${numberLabel(c.settings['shapeSize'], 56)} pt', Icons.aspect_ratio),
        ],
        option('ink-width', '${id == 'shape' ? '선 ' : ''}$width pt', Icons.line_weight),
        option('ink-color', id == 'shape' ? '선 색상' : '색상', Icons.palette_outlined, color: Color(c.color)),
        if (id == 'pen') option('ink-pressure', const ['일정', '약', '보통', '강'][(c.settings['penPressure'] as int? ?? 0).clamp(0, 3)], Icons.speed),
        if (id == 'highlighter') option('ink-transparency', '${numberLabel((1 - number(c.settings['highlightOpacity'], .4)) * 100, 60)}%', Icons.opacity),
        if (id == 'shape') ...[
          option('shape-fill', const {'none':'채움 없음', 'light':'연하게', 'filled':'채움'}[c.settings['shapeFill']] ?? '채움 없음', Icons.format_color_fill),
          option('shape-line', const {'dash':'파선', 'dot':'점선'}[c.settings['shapeStroke']] ?? '실선', Icons.horizontal_rule),
          if (_canStamp && c.shape != 'circle' && c.shape != 'ellipse')
            option('shape-fillet', '필렛 ${numberLabel(c.settings['shapeFillet'], 0)} pt', Icons.rounded_corner),
          action('자 · 각도기', Icons.straighten, () => c.setting('guides', c.settings['guides'] != true),
            selected: c.settings['guides'] == true),
        ],
        option('presets', '프리셋', Icons.star_border),
      ],
      'laser' => [
        for (final (value, label, icon) in _laserStyles)
          action(label, icon, () => c.setting('laserStyle', value), selected: (c.settings['laserStyle'] ?? 'tail') == value),
        option('laser-color', '색상', Icons.palette_outlined, color: Color(c.settings['laserColor'] as int? ?? 0xffff312b)),
        option('laser-size', '크기', Icons.adjust), option('laser-duration', '지속 시간', Icons.timer_outlined),
      ],
      'eraser' => [
        action('획', Icons.gesture, () => c.setting('wholeEraser', true), selected: c.settings['wholeEraser'] == true),
        action('영역', Icons.select_all, () => c.setting('wholeEraser', false), selected: c.settings['wholeEraser'] != true),
        option('eraser-size', '$width pt', Icons.line_weight),
        action('형광펜만', Icons.border_color_outlined, () => c.setting('highlightEraser', c.settings['highlightEraser'] != true),
          selected: c.settings['highlightEraser'] == true),
        action('이전 도구 복귀', Icons.undo, () => c.setting('returnToPen', c.settings['returnToPen'] != true),
          selected: c.settings['returnToPen'] == true),
        action('전체 지우기', Icons.delete_outline, c.locked ? null : _clearInk),
      ],
      'import' => [
        if (Platform.isAndroid) action('촬영', Icons.photo_camera_outlined, () => _insertImage(camera: true)),
        action('갤러리', Icons.photo_library_outlined, () => _insertImage(gallery: true)),
        action('그림 파일', Icons.add_photo_alternate_outlined, _insertImage),
        action('문서 파일', Icons.file_open_outlined, _insertFile),
        action('영역 참조', Icons.crop_free, () => _selectTool(InkTool.figure), selected: c.tool == InkTool.figure),
      ],
      'paper' => [Builder(builder: (anchor) => ToolFilter(label: '용지 설정', icon: Icons.description_outlined,
        selected: _filter?.id == 'paper', onTap: () => _pageSettings(anchor: anchor, side: popupSide ?? side)))],
      'screen' => [
        action('전체화면', Icons.fullscreen, () => setState(() { openPanel = null; immersive = true; pagesExpanded = false; })),
        action(c.hideInk ? '필기 표시' : '필기 숨김', Icons.draw_outlined, () => c.state('hideInk', !c.hideInk), selected: c.hideInk),
      ],
      'grid' => [
        option('grid', '그리드 설정', Icons.grid_on),
        if (c.gridFor(c.activeId!) != null)
          action('그리드 숨김', Icons.grid_off, () => c.hideGrid(c.activeId!)),
      ],
      'presentation' => [
        action('시작', Icons.play_circle_outline, () {
          c.state('laser', false);
          setState(() { presenting = true; openPanel = null; pagesExpanded = false; });
        }),
        action('대본 편집', Icons.notes, () => _showPanel('script')),
      ],
      _ => <Widget>[],
    };
    if (options.isEmpty) return null;
    return TextFieldTapRegion(child: TapRegion(groupId: _filterRegion,
      child: SizedBox(height: side ? null : 32,
        child: SingleChildScrollView(
          key: PageStorageKey(('tool-filters', id, side)), scrollDirection: side ? Axis.vertical : Axis.horizontal,
          child: Flex(direction: side ? Axis.vertical : Axis.horizontal, mainAxisSize: MainAxisSize.min,
            children: [for (final filter in options) Padding(
              padding: side ? const EdgeInsets.only(bottom: 6) : const EdgeInsets.only(right: 6),
              child: filter,
            )]),
        ),
      ),
    ));
  }

  bool get _canStamp => c.shape != 'line' && c.shape != 'arrow';

  void _toggleFilter(String id, BuildContext anchorContext, bool side) {
    if (_filter?.id == id) {
      _closeFilter();
      return;
    }
    final anchor = anchorContext.findRenderObject();
    final stack = _workspaceStack.currentContext?.findRenderObject();
    if (anchor is! RenderBox || stack is! RenderBox) return;
    final origin = anchor.localToGlobal(Offset.zero, ancestor: stack);
    c.inlineFormatting = id.startsWith('text-') && c.inlineText != null;
    setState(() => _filter = (id: id, anchor: origin & anchor.size,
      height: stack.size.height, side: side, left: c.leftHand));
  }

  void _closeFilter() {
    if (_filter == null) return;
    if (c.inlineFormatting) {
      c.inlineFormatting = false;
      c.focusInlineText?.call();
    }
    setState(() => _filter = null);
  }

  Widget _filterPopup(Size size) {
    final filter = _filter!;
    final wide = filter.id == 'paper' || filter.id == 'presets';
    final width = math.min(size.width - 16, wide ? 386.0 : 325.0);
    final anchor = filter.anchor.shift(Offset(0, filter.side ? 0 : size.height - filter.height));
    final x = filter.side ? (filter.left ? anchor.right + 6 : anchor.left - width - 6) : anchor.left;
    final below = size.height - anchor.bottom;
    final above = anchor.top;
    final opensBelow = !filter.side && below >= above;
    final cap = (filter.side ? size.height - 16 : math.max(below, above) - 12)
      .clamp(0.0, wide ? 480.0 : 370.0);
    return Positioned(
      left: x.clamp(8.0, math.max(8.0, size.width - width - 8)),
      top: filter.side ? (anchor.top - 4).clamp(8.0, math.max(8.0, size.height - cap - 8)) :
        opensBelow ? math.max(8, anchor.bottom + 6) : null,
      bottom: !filter.side && !opensBelow ? math.max(8, size.height - anchor.top + 6) : null,
      width: width,
      child: TapRegion(groupId: _filterRegion, consumeOutsideTaps: true,
        onTapOutside: (_) => _closeFilter(),
        child: TextFieldTapRegion(child: TweenAnimationBuilder<double>(
          key: ValueKey(filter.id), tween: Tween(begin: 0, end: 1),
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : motion,
          curve: Curves.easeOutCubic,
          builder: (context, value, child) => Opacity(opacity: value,
            child: Transform.translate(offset: Offset(0, (opensBelow ? -5 : 5) * (1 - value)), child: child)),
          child: Material(key: const ValueKey('tool-popover'), color: context.toolSurface, elevation: 4,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: context.toolLine)),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(constraints: BoxConstraints(maxHeight: cap), child: _filterBody(filter.id))),
        )),
      ),
    );
  }

  Widget _filterBody(String key) {
    if (key.startsWith('text-')) return _textStylePanel(key.substring(5));
    if (key == 'grid') return _gridPanel();
    if (key == 'paper') return _details('용지 설정', _paperControls!);
    if (key == 'presets') return _presets();
    final group = c.toolGroup(c.tool);
    final highlight = group == InkTool.highlighter;
    final shape = group == InkTool.shape;
    final (title, content) = switch (key) {
      'pen-type' => ('펜 종류', Column(children: [
        _segments('종류', c.tool, [for (final type in WorkspaceController.penTools)
          (type, type == InkTool.pen ? '볼펜' : type == InkTool.brush ? '붓펜' : toolNames[type.index])],
          (type) { c.setTool(type); }),
        _InkSample(controller: c, tool: c.tool, color: Color(c.color), width: c.width,
          pressure: c.settings['penPressure'] as int? ?? 0, opacity: 1),
      ])),
      'ink-width' => ('굵기', _slider('굵기', c.width, 1, shape ? 8 : 40, (value) => c.setting('width', value), unit: 'pt')),
      'ink-color' => ('색상', _swatches(highlight ? _highlightColors : _inkColors, c.color, (color) => c.setting('color', color))),
      'ink-pressure' => ('필압', _segments('필압', c.settings['penPressure'] as int? ?? 0,
        const [(0, '일정'), (1, '약'), (2, '보통'), (3, '강')], (value) => c.setting('penPressure', value))),
      'ink-transparency' => ('투명도', Column(children: [
        _slider('투명도', (1 - number(c.settings['highlightOpacity'], .4)) * 100,
          0, 100, (value) => c.setting('highlightOpacity', 1 - value / 100),
          unit: '%', opacityColor: Color(c.color)),
        _InkSample(controller: c, tool: c.tool, color: Color(c.color), width: c.width,
          pressure: 0, opacity: number(c.settings['highlightOpacity'], .4)),
      ])),
      'eraser-size' => ('지우개 크기', _segments('크기', c.width,
        const [(2.0, '작게'), (5.0, '보통'), (9.0, '크게')], (value) => c.setting('width', value))),
      'laser-color' => ('레이저 색상', _swatches(const [0xffd0504a, 0xff699b78, 0xff648bbd, 0xffd9b64e],
        c.settings['laserColor'] as int? ?? 0xffff312b, (color) => c.setting('laserColor', color))),
      'laser-size' => ('레이저 크기', _segments('크기', c.settings['laserSize'] as int? ?? 1,
        const [(0, '작게'), (1, '보통'), (2, '크게')], (value) => c.setting('laserSize', value))),
      'laser-duration' => ('지속 시간', _segments('시간', c.settings['laserFade'] as int? ?? 1,
        const [(0, '짧게'), (1, '보통'), (2, '길게')], (value) => c.setting('laserFade', value))),
      'shape-type' => ('도형 종류', Wrap(spacing: 4, runSpacing: 4, children: [
        for (final (value, label, icon) in _shapeTypes) _miniButton(label, icon, 52,
          () { c.setting('shape', value); _closeFilter(); }, selected: c.shape == value),
      ])),
      'shape-size' => ('도형 크기', _slider('크기', number(c.settings['shapeSize'], 56),
        5, 150, (value) => c.setting('shapeSize', value), unit: 'pt')),
      'shape-fillet' => ('전체 필렛', _slider('필렛', number(c.settings['shapeFillet'], 0),
        0, 75, (value) => c.setting('shapeFillet', value), unit: 'pt')),
      'shape-line' => ('선 모양', _segments('모양', c.settings['shapeStroke'] as String? ?? 'solid',
        const [('solid', '실선'), ('dash', '파선'), ('dot', '점선')], (value) => c.setting('shapeStroke', value))),
      'shape-fill' => ('채움', Column(children: [
        _segments('채움', c.settings['shapeFill'] as String? ?? 'none',
          const [('none', '없음'), ('light', '연하게'), ('filled', '채움')],
          (value) => c.setting('shapeFill', value)),
        if (c.settings['shapeFill'] != null && c.settings['shapeFill'] != 'none')
          _swatches(_inkColors, c.settings['shapeFillColor'] as int? ?? c.color,
            (value) => c.setting('shapeFillColor', value)),
      ])),
      _ => throw StateError('Unknown tool setting $key'),
    };
    return _details(title, content);
  }

  Widget _presets() {
    final group = c.toolGroup(c.tool);
    final current = c.currentPreset;
    final available = c.presets.where((preset) => c.toolGroup(preset.tool) == group);
    final favorites = available.where((preset) => preset.favorite);
    final recent = {current.key: current, for (final preset in available.where((p) => !p.favorite).take(3))
      preset.key: preset}..removeWhere((key, _) => favorites.any((preset) => preset.key == key));
    Widget row(ToolPreset preset) {
      final shape = preset.options['shape'] as String?;
      final label = shape == null ? '${preset.width.toStringAsFixed(1)} pt' :
        _shapeTypes.firstWhere((entry) => entry.$1 == shape, orElse: () => _shapeTypes.first).$2;
      return Row(children: [
        Expanded(child: ToolFilter(label: label, icon: _penIcon(preset.tool), tint: Color(preset.color),
          selected: current.key == preset.key, onTap: () => c.usePreset(preset))),
        IconButton(tooltip: preset.favorite ? '즐겨찾기 해제' : '즐겨찾기 추가',
          icon: Icon(preset.favorite ? Icons.star : Icons.star_border, size: 19),
          onPressed: () => c.favorite(preset)),
      ]);
    }
    return _details('프리셋', Column(children: [
      for (final preset in favorites)
        DragTarget<ToolPreset>(
          onWillAcceptWithDetails: (details) => details.data.key != preset.key,
          onAcceptWithDetails: (details) => c.reorderPreset(details.data, preset),
          builder: (context, candidates, _) => AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            decoration: BoxDecoration(border: candidates.isNotEmpty ? Border(top: BorderSide(color: context.toolAccent, width: 2)) : null),
            child: LongPressDraggable<ToolPreset>(data: preset,
              onDragStarted: HapticFeedback.selectionClick,
              feedback: Material(child: SizedBox(width: 185, child: row(preset))),
              childWhenDragging: Opacity(opacity: .3, child: row(preset)), child: row(preset)),
          ),
        ),
      for (final preset in recent.values) row(preset),
    ]));
  }

  static const _shapeTypes = [
    ('rectangle', '사각형', Icons.rectangle_outlined), ('circle', '원', Icons.circle_outlined),
    ('star', '별', Icons.star_outline), ('line', '직선', Icons.show_chart),
    ('arrow', '화살표', Icons.arrow_forward), ('square', '정사각형', Icons.crop_square),
    ('ellipse', '타원', Icons.panorama_fish_eye), ('triangle', '삼각형', Icons.change_history),
    ('polygon', '오각형', Icons.pentagon_outlined), ('hexagon', '육각형', Icons.hexagon_outlined),
  ];

  static const _laserStyles = [
    ('dot', '점', Icons.fiber_manual_record), ('ring', '원', Icons.radio_button_unchecked),
    ('tail', '궤적', Icons.gesture),
  ];

  Widget _miniButton(String label, IconData? icon, double size, VoidCallback? onTap, {
    String? glyph,
    bool fillWidth = false,
    bool selected = false, bool floating = false, bool underline = false, Color? tint, VoidCallback? onDoubleTap, VoidCallback? onLongPress,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final color = onTap == null ? scheme.onSurface.withValues(alpha: .38) : tint ?? (selected ? scheme.primary : scheme.onSurface);
    final radius = BorderRadius.circular(floating ? size / 2 : 7);
    return Tooltip(message: label, excludeFromSemantics: true, child: Semantics(
      button: true, selected: selected, label: label,
      child: Material(
        color: selected && !underline ? (c.dark ? const Color(0xff464239) : const Color(0xffe8e1d1))
            : floating ? scheme.surface : Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: radius,
          side: floating || fillWidth || selected
            ? BorderSide(color: selected ? alignGold : scheme.outlineVariant) : BorderSide.none),
        child: _ToolPressFeedback(radius: radius, border: scheme.primary,
          onTap: onTap, onDoubleTap: onDoubleTap, onLongPress: onLongPress,
          child: SizedBox(width: fillWidth ? double.infinity : size, height: size, child: ExcludeSemantics(child: Column(
            mainAxisAlignment: MainAxisAlignment.center, children: [
              if (icon != null) Icon(icon, size: math.min(_layout.icon, size * .46), color: color),
              if (glyph != null) Text(glyph, maxLines: 1, style: TextStyle(fontSize: math.min(_layout.icon * .82, size * .39), fontWeight: FontWeight.w600, color: color)),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child: FittedBox(fit: BoxFit.scaleDown,
                child: Text(label, maxLines: 1, style: TextStyle(fontSize: floating ? math.min(_layout.label, size * .23) : _layout.label,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500, color: selected ? scheme.primary : scheme.onSurface)))),
              if (underline) Container(width: 14, height: 2,
                color: selected ? alignGold : Colors.transparent),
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

  double _panelWidth(String name, double available, bool side) {
    if (pagesExpanded) return available - 16;
    final cap = switch (name) {
      'manage' => _layout.tablet ? 720.0 : 560.0,
      'pen' || 'highlighter' => _layout.tablet ? 520.0 : 400.0,
      'eraser' || 'laser' => _layout.tablet ? 440.0 : 380.0,
      _ => _layout.tablet ? 560.0 : 460.0,
    };
    return math.min(cap, available * (side ? (_layout.tablet ? .58 : .46) : name == 'manage' ? .96 : .90));
  }

  Widget _panelContents(String name, Size viewport) {
    if (name == 'manage' || name == 'script') {
      final documentPages = name == 'manage' && c.inDocuments;
      final documentPanel = c.inDocuments;
      final maximum = math.min(viewport.height * .78, _layout.tablet ? 660.0 : 480.0);
      final pages = c.active?.pages.length ?? 0;
      final compact = name == 'manage' && c.inDocuments && pages <= 3;
      return SizedBox(height: documentPanel ? null : compact ? math.min(maximum, 355.0) : maximum,
        child: BPanel(
        key: ValueKey((name, c.activeId)), controller: c, pdf: widget.pdf,
        showScript: name == 'script', expanded: pagesExpanded,
        onResize: name != 'manage' || !c.inDocuments ? null : () => setState(() => pagesExpanded = !pagesExpanded),
        onClose: _closePanel,
        onTools: documentPanel ? () => _showPanel('tools') : null,
        scroll: documentPages ? _pageScroll : null,
        onDragActive: documentPages ? (value) => _pageDragging.value = value : null,
        onImport: _insertPdf, onExtract: _extract,
        onNewPage: _newPage, onPageSettings: () => _pageSettings(),
      ));
    }
    if (name == 'paper' && _paperControls != null) return _details('용지 설정', _paperControls!);
    return _exportPanel();
  }

  Widget _textStylePanel(String mode) {
    final family = c.textValue('fontFamily') as String? ?? '';
    final families = <String, String>{
      '': '시스템 기본',
      if (family.isNotEmpty) family: family,
      if (Theme.of(context).platform == TargetPlatform.windows) ...{
        'Malgun Gothic': '고딕', 'Batang': '명조', 'Consolas': '고정 폭',
      } else ...{
        'sans-serif': '고딕', 'serif': '명조', 'monospace': '고정 폭',
      },
    };
    return TextFieldTapRegion(child: _details(switch (mode) {
      'font' => '글꼴', 'size' => '글자 크기', 'color' => '글자색',
      'align' => '정렬', _ => '줄 간격',
    }, Column(children: [
      if (mode == 'font')
        for (final entry in families.entries)
          ListTile(
            title: Text(entry.value),
            subtitle: Text('안녕하세요, 282Hz입니다',
              style: TextStyle(fontFamily: entry.key.isEmpty ? null : entry.key)),
            selected: family == entry.key,
            trailing: family == entry.key ? const Icon(Icons.check) : null,
            onTap: () => c.textSetting('fontFamily', entry.key.isEmpty ? null : entry.key),
          ),
      if (mode == 'size') Row(children: [
        IconButton(tooltip: '글자 크기 줄이기', icon: const Icon(Icons.remove),
          onPressed: () => c.textSetting('textSize', (number(c.textValue('textSize'), 18) - 1).clamp(8.0, 72.0))),
        Expanded(child: _slider('크기', number(c.textValue('textSize'), 18), 8, 72,
          (value) => c.textSetting('textSize', value), unit: 'pt', showLabel: false)),
        IconButton(tooltip: '글자 크기 늘리기', icon: const Icon(Icons.add),
          onPressed: () => c.textSetting('textSize', (number(c.textValue('textSize'), 18) + 1).clamp(8.0, 72.0))),
      ]),
      if (mode == 'color') _swatches(_inkColors, c.textValue('textColor') as int? ?? c.color,
        (value) => c.textSetting('textColor', value)),
      if (mode == 'color') _segments('배경',
        c.textValue('textBackground') as int? ?? 0, const [(0, '없음'), (0x66f2d34f, '강조색')],
        (value) => c.textSetting('textBackground', value)),
      if (mode == 'align') _segments('정렬', c.textValue('textAlign') as String? ?? 'left',
        const [('left', '왼쪽'), ('center', '가운데'), ('right', '오른쪽')],
        (value) => c.textSetting('textAlign', value)),
      if (mode == 'paragraph') _segments('줄 간격', number(c.textValue('textLineHeight'), 1.35),
        const [(1.15, '좁게'), (1.35, '보통'), (1.6, '넓게')],
        (value) => c.textSetting('textLineHeight', value)),
    ])));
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
        FilledButton.tonal(style: tonalActionStyle(context), onPressed: () => _applyGrid(selected, false), child: const Text('현재 창에 설정')),
        FilledButton(onPressed: () => _applyGrid(selected, true), child: const Text('모든 창에 설정')),
      ]),
    ]));
  }

  void _applyGrid(String value, bool all) {
    final ids = all ? {...c.tabs, if (referenceId != null) referenceId!} : {c.activeId!};
    c.applyGrid(GridPreset.values.byName(value), ids);
    _closeFilter();
  }

  static const _inkColors = [0xff29333d, 0xffffffff, 0xffb75e54, 0xffc6a555, 0xff6d91a9, 0xff729581];
  static const _highlightColors = [0xffe7ca63, 0xffedb27b, 0xffdfa0b8, 0xffa4c392, 0xff95b7d5, 0xffb7a0cb];
  static const _paperColors = [0xffffffff, 0xfff1e9d9, 0xffd7dbe2, 0xff292c2f];

  Widget _swatches(List<int> colors, int selected, ValueChanged<int> change) => SwatchRow(
    colors: colors, selected: selected, onChanged: change,
    onCustom: () async {
      final color = await colorPanel(context, c, initial: selected);
      if (mounted && color != null) change(color);
    },
  );

  Widget _segments<T>(String label, T selected, List<(T, String)> choices, ValueChanged<T> change) => OptionRow(
    label: label, choices: choices, isSelected: (value) => selected == value, onChanged: change,
  );

  Widget _details(String title, Widget body, {Widget? action}) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(_layout.padding, 0, _layout.padding, _layout.padding),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, fontSize: _layout.title))),
        ?action,
        IconButton(tooltip: '닫기', onPressed: _filter != null ? _closeFilter : _closePanel, icon: const Icon(Icons.close, size: 18)),
      ]),
      body,
    ]),
  );

  Size _paperSize(String paper, bool landscape) {
    final size = switch (paper) {
      'A5' => const Size(419.53, 595.28),
      '16:9' => const Size(960, 540),
      _ => const Size(595.28, 841.89),
    };
    return landscape == (size.width > size.height) ? size : Size(size.height, size.width);
  }

  Future<void> _newDocument() async {
    final input = TextEditingController();
    final title = await panel<String>(context, '새 파일', (ctx) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(Icons.description_outlined, size: 68, color: Theme.of(ctx).colorScheme.outline),
        const SizedBox(height: 12),
        TextField(controller: input,
          decoration: const InputDecoration(labelText: '파일 이름', hintText: '제목 없는 노트'),
          onSubmitted: (value) => Navigator.pop(ctx, value.trim())),
        const SizedBox(height: 12),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(ctx, input.text.trim()), child: const Text('생성')),
        ]),
      ],
    ), maxWidth: _layout.tablet ? 480 : 360);
    Future<void>.delayed(const Duration(milliseconds: 400), input.dispose);
    if (!mounted || title == null) return;
    final paper = c.settings['defaultPaper'] as String? ?? 'A4';
    final size = _paperSize(paper, c.settings['defaultLandscape'] as bool? ?? (paper == '16:9'));
    c.addDocument(title.isEmpty ? '제목 없는 노트' : title, pages: [
      NotePage(width: size.width, height: size.height, paperColor: c.settings['defaultPaperColor'] as int? ?? 0xffffffff),
    ]);
  }

  Widget _slider(String label, double value, double min, double max, ValueChanged<double> change,
      {required String unit, Color? opacityColor, bool showLabel = true}) => Row(children: [
    if (showLabel) SizedBox(width: 48, child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
    Expanded(child: Stack(alignment: Alignment.center, children: [
      if (opacityColor != null)
        Positioned(left: 22, right: 22, height: 9, child: CustomPaint(painter: _OpacityTrack(opacityColor))),
      SliderTheme(
        data: opacityColor == null ? SliderTheme.of(context) : SliderTheme.of(context).copyWith(
          activeTrackColor: Colors.transparent, inactiveTrackColor: Colors.transparent),
        child: Slider(value: value.clamp(min, max), min: min, max: max,
          divisions: (max - min).round(), onChanged: change),
      ),
    ])),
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

  void _backup() => panel<void>(context, '백업 및 복원', (ctx) => Column(children: [
    ListTile(leading: const Icon(Icons.ios_share), title: const Text('백업 파일 내보내기'),
      onTap: () {
        Navigator.pop(ctx);
        setState(() { exportFormat = 'ALIGN'; openPanel = 'export'; });
      }),
    ListTile(leading: const Icon(Icons.file_open_outlined), title: const Text('백업 파일 불러오기'),
      onTap: () { Navigator.pop(ctx); _import(); }),
  ]));

  void _help() => panel<void>(context, '사용 안내', (ctx) => const Column(children: [
    ListTile(leading: Icon(Icons.folder_open_outlined), title: Text('문서 탭과 폴더 홈'),
      subtitle: Text('상단 폴더 아이콘으로 돌아가고, 열린 문서는 탭을 눌러 이어서 봅니다. 문서 탭을 아래로 끌면 참고창이 열립니다.')),
    ListTile(leading: Icon(Icons.edit_outlined), title: Text('필기 도구 설정'),
      subtitle: Text('펜, 형광펜, 레이저, 지우개를 고른 다음 문서 방향에 나타나는 설정을 누릅니다.')),
    ListTile(leading: Icon(Icons.swipe_outlined), title: Text('세로 화면에서 도구 찾기'),
      subtitle: Text('도구 줄 끝까지 밀면 다음 주제가 나옵니다. 손잡이를 누르면 전체 도구를 볼 수 있습니다.')),
  ]));

  void _settings() => Navigator.of(context).push(MaterialPageRoute<void>(builder: (context) =>
    StatefulBuilder(builder: (context, update) {
    Widget heading(String label) => Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 5),
      child: Align(alignment: Alignment.centerLeft, child: Text(label,
        style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant))));
    Widget toggle(String key, String label, {bool defaultValue = false}) => SwitchListTile(
      dense: true, title: Text(label), value: c.settings[key] as bool? ?? defaultValue,
      onChanged: (value) { c.setting(key, value); update(() {}); },
    );
    Widget option<T>(String key, String label, T current, List<(T, String)> values) => ListTile(
      dense: true, title: Text(label), trailing: DropdownButton<T>(
        underline: const SizedBox.shrink(), value: current,
        items: [for (final (value, name) in values) DropdownMenuItem(value: value, child: Text(name))],
        onChanged: (value) { if (value != null) { c.setting(key, value); update(() {}); } },
      ),
    );
    return Scaffold(appBar: AppBar(title: const Text('설정')), body: SafeArea(child: Center(
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 720), child: ListView(children: [
      heading('화면과 조작'),
      toggle('dark', '다크 모드'),
      option('leftHand', '조작 방향', c.leftHand, const [(false, '오른손'), (true, '왼손')]),
      option('toolSize', '도구 크기', number(c.settings['toolSize'], 48),
        const [(48.0, '기본'), (56.0, '크게'), (64.0, '더 크게')]),
      toggle('portraitSideTools', '세로에서도 도구를 옆에 표시'),
      toggle('night', '문서 야간 모드'),
      heading('필기 환경'),
      toggle('palmRejection', '손바닥 방지', defaultValue: true),
      option('inkSmoothing', '글씨 보정',
        c.settings['inkSmoothing'] as int? ?? (c.settings['smooth'] == false ? 0 : 2),
        const [(0, '없음'), (1, '약'), (2, '보통'), (3, '강')]),
      option('inkInput', '필기 입력', c.settings['inkInput'] as String? ?? 'auto',
        const [('auto', '자동'), ('pen', '스타일러스'), ('touch', '손가락')]),
      heading('문서 기본값'),
      option('defaultPaper', '기본 용지', c.settings['defaultPaper'] as String? ?? 'A4',
        const [('A4', 'A4'), ('A5', 'A5'), ('16:9', '16:9')]),
      option('defaultLandscape', '기본 용지 방향',
        c.settings['defaultLandscape'] as bool? ?? (c.settings['defaultPaper'] == '16:9'),
        const [(false, '세로'), (true, '가로')]),
      option('defaultPaperColor', '기본 용지 색상', c.settings['defaultPaperColor'] as int? ?? 0xffffffff,
        const [(0xffffffff, '흰색'), (0xfff1e9d9, '아이보리'), (0xffd7dbe2, '회색'), (0xff292c2f, '검정')]),
      ListTile(dense: true, title: const Text('기본 글꼴'),
        trailing: Text(c.settings['fontFamily'] as String? ?? '시스템'), onTap: () async {
          final value = await askText(context, '기본 글꼴', value: c.settings['fontFamily'] as String? ?? '',
            label: '설치된 글꼴 이름');
          if (context.mounted && value != null) { c.setting('fontFamily', value); update(() {}); }
        }),
      option('exportDefault', '내보내기 기본값', c.settings['exportDefault'] as String? ?? 'pdf',
        const [('pdf', 'PDF'), ('pptx', 'PPTX'), ('png', 'PNG'), ('align', 'Align')]),
      heading('데이터 및 정보'),
      ListTile(dense: true, title: const Text('백업 및 복원'), trailing: const Icon(Icons.chevron_right), onTap: _backup),
      ListTile(dense: true, title: const Text('사용 안내'), trailing: const Icon(Icons.chevron_right), onTap: _help),
      const SizedBox(height: 16),
      const Center(child: Text('ALIGN NOTES · by 282Hz')),
      const SizedBox(height: 24),
    ])))));
  })));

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

  void _insertMemo() {
    final id = c.activeId;
    final page = c.page;
    if (id == null || page == null || c.locked) return;
    final visible = documentViews[id]?.currentState?.visiblePageBounds(page)
        ?? (Offset.zero & Size(page.width, page.height));
    final rect = Rect.fromCenter(center: visible.center,
      width: math.min(180, visible.width * .84), height: math.min(72, visible.height * .84));
    c.mutatePage((target) => target.objects.add(PageObject(
      kind: 'memo', annotation: true, x: rect.left, y: rect.top,
      width: rect.width, height: rect.height, fontSize: 14,
    )), documentId: id, pageId: page.id);
    _selectTool(InkTool.lasso);
  }

  Future<void> _insertEquation() async {
    final document = c.active;
    final page = c.page;
    final store = widget.pdf?.store;
    if (document == null || page == null || store == null || c.locked) return;
    final visible = documentViews[document.id]?.currentState?.visiblePageBounds(page)
        ?? (Offset.zero & Size(page.width, page.height));
    final paper = Color(page.paperColor);
    final ink = paper.computeLuminance() < .3 ? const Color(0xfff3f4f5) : const Color(0xff29333d);
    final result = await editEquation(context, paper: paper, ink: ink, leftHand: c.leftHand);
    if (!mounted || result == null || c.locked) return;
    await run('수식 삽입', () async {
      final asset = await store.putBlob(result.png);
      if (!mounted || c.locked || !identical(c.data.documents[document.id], document) ||
          !document.pages.contains(page)) return;
      final scale = math.min(1.0, math.min(visible.width * .9 / result.size.width,
          visible.height * .9 / result.size.height));
      final rect = Rect.fromCenter(center: visible.center,
          width: result.size.width * scale, height: result.size.height * scale);
      c.mutatePage((p) => p.objects.add(PageObject(
        kind: 'equation', text: result.source, asset: asset,
        x: rect.left, y: rect.top, width: rect.width, height: rect.height,
        color: ink.toARGB32(), fontSize: equationFontSize * scale, annotation: true,
      )), documentId: document.id, pageId: page.id);
      c.setTool(InkTool.lasso);
    });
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
    _closeFilter();
    setState(() {
      searching = false;
      exportFormat = c.inDocuments
        ? switch (c.settings['exportDefault']) {'pptx' => 'PPTX', 'png' => 'PNG', 'align' => 'ALIGN', _ => 'PDF'}
        : 'ALIGN';
      includeGrid = false;
      includeInk = true;
      includeScript = false;
      openPanel = 'export';
    });
  }

  Widget _exportPanel() {
    final doc = c.inDocuments ? c.active : null;
    final formats = [
      if (doc != null) ...const [
        ('PDF', Icons.picture_as_pdf_outlined), ('PPTX', Icons.slideshow_outlined),
        ('대본 TXT', Icons.notes), ('PNG', Icons.image_outlined), ('JPG', Icons.photo_outlined),
      ],
      if (doc?.metadata['originalText'] is String) ('TXT', Icons.description_outlined),
      ('ALIGN', Icons.inventory_2_outlined),
    ];
    final annotated = doc != null && const ['PDF', 'PPTX', 'PNG', 'JPG'].contains(exportFormat);
    final image = exportFormat == 'PNG' || exportFormat == 'JPG';
    return _details('공유 · 내보내기', Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('파일 형식', style: TextStyle(fontSize: 12)),
        SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
          for (final (format, icon) in formats) _miniButton(
            format == 'TXT' ? '원본 TXT' : format, icon, 54,
            () => setState(() => exportFormat = format), selected: format == exportFormat,
          ),
        ])),
        if (doc != null) ...[
          _exportOption('필기 포함', includeInk, annotated ? (value) => setState(() => includeInk = value) : null),
          _exportOption('그리드 포함', includeGrid, annotated && c.gridFor(doc.id) != null
              ? (value) => setState(() => includeGrid = value) : null),
          _exportOption('대본 함께 내보내기', includeScript, exportFormat == 'PDF'
              ? (value) => setState(() => includeScript = value) : null),
        ],
        if (image) _segments('화질', exportWidth, const [(1800.0, '표준'), (3000.0, '고화질')],
          (value) => setState(() => exportWidth = value)),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          FilledButton.tonal(style: tonalActionStyle(context), onPressed: () => _sendExport(exportFormat), child: const Text('파일 저장')),
          const SizedBox(width: 7),
          FilledButton(onPressed: () => _sendExport(exportFormat, share: true), child: const Text('공유')),
        ]),
      ],
    ));
  }

  Widget _exportOption(String label, bool value, ValueChanged<bool>? change) => CheckboxListTile(
    dense: true, contentPadding: EdgeInsets.zero, title: Text(label, style: const TextStyle(fontSize: 13)),
    value: change != null && value, onChanged: change == null ? null : (value) => change(value ?? false),
  );

  Future<void> _sendExport(String format, {bool share = false}) async {
    final service = transfer;
    final doc = c.inDocuments ? c.active : null;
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
    Future<void> output(String name, Uint8List bytes, String mime) async {
      if (share) {
        await SharePlus.instance.share(ShareParams(
          files: [XFile.fromData(bytes, mimeType: mime)],
          fileNameOverrides: [name],
          title: 'Align Notes',
        ));
      } else {
        await service.saveAs(name, bytes);
      }
    }
    await run('$format 내보내기', () async {
      if (format == 'ALIGN') {
        await output('Align Notes.align', await service.exportWorkspace(), 'application/zip');
        return;
      }
      final document = includeInk ? doc! : NoteDocument(
        id: doc!.id, title: doc.title, metadata: doc.metadata,
        pages: [for (final p in doc.pages) NotePage.fromJson(p.toJson()..['strokes'] = [])],
      );
      final title = safeFilename(document.title.replaceFirst(RegExp(r'\.[a-zA-Z0-9]+$'), ''));
      switch (format) {
        case 'PDF':
          if (includeScript) {
            await output('$title.zip', await service.exportPresentationBundle(document, title, grid: grid), 'application/zip');
          } else {
            await output('$title.pdf', await service.exportPdf(document, grid: grid), 'application/pdf');
          }
        case '대본 TXT':
          await output('$title-대본.txt', service.exportScript(document), 'text/plain');
        case 'TXT':
          await output('$title.txt', Uint8List.fromList(utf8.encode(document.metadata['originalText'] as String)), 'text/plain');
        case 'PPTX':
          await output('$title.pptx', await service.exportPptx(document, grid: grid),
            'application/vnd.openxmlformats-officedocument.presentationml.presentation');
        case 'PNG':
        case 'JPG':
          if (document.pages.length == 1 && format == 'PNG') {
            await output('$title.png',
              await service.renderPage(document.pages.first, grid: grid, maxWidth: exportWidth), 'image/png');
          } else {
            await output('$title-${format.toLowerCase()}.zip',
              await service.exportImages(document, jpeg: format == 'JPG', grid: grid, maxWidth: exportWidth),
              'application/zip');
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
  void _pageSettings({BuildContext? anchor, bool side = false}) {
    final doc = c.active;
    final current = c.page;
    if (doc == null || current == null) return;
    var background = current.background;
    var layout = current.layout;
    var landscape = current.width > current.height;
    var rotatePaper = false;
    var fill = false;
    var paper = '유지';
    var color = current.paperColor;
    final controls = StatefulBuilder(builder: (context, update) {
      Future<void> apply(bool all) async {
        if (!await confirmDelete(context, all ? '이 문서의 모든 페이지에 용지 설정을 적용할까요?' :
            '현재 페이지에 용지 설정을 적용할까요?', title: '용지 설정 적용', action: '적용')) return;
        if (!mounted || c.locked || c.active != doc || !doc.pages.contains(current)) return;
        c.checkpoint();
        for (final page in all ? doc.pages : [current]) {
          page.background = background;
          page.paperColor = color;
          if (page.layout != layout) {
            page.layout = layout;
            _applyTextLayout(page);
          }
          final original = Size(page.width, page.height);
          final size = paper != '유지'
            ? _paperSize(paper, landscape)
            : !rotatePaper || landscape == (page.width > page.height) ? original : Size(page.height, page.width);
          if (size == original) continue;
          final sx = size.width / page.width, sy = size.height / page.height;
          final scale = fill ? math.max(sx, sy) : math.min(sx, sy);
          final dx = (size.width - page.width * scale) / 2, dy = (size.height - page.height * scale) / 2;
          for (final stroke in page.strokes) {
            stroke.width *= scale;
            stroke.points = stroke.points.map((point) =>
              InkPoint(point.x * scale + dx, point.y * scale + dy, point.p, point.t, point.tilt)).toList();
          }
          for (final object in page.objects) {
            object.x = object.x * scale + dx;
            object.y = object.y * scale + dy;
            object.width *= scale;
            object.height *= scale;
            object.fontSize *= scale;
            if (object.fillet != null) object.fillet = object.fillet! * scale;
            object.corners = [for (final corner in object.corners) corner * scale];
          }
          page.sourceScale *= scale;
          page.sourceX = page.sourceX * scale + dx;
          page.sourceY = page.sourceY * scale + dy;
          page.width = size.width;
          page.height = size.height;
        }
        c.changed();
        if (_filter?.id == 'paper') {
          _closeFilter();
        } else {
          _closePanel();
        }
      }
      final outline = Theme.of(context).colorScheme.outlineVariant;
      final original = Size(current.width, current.height);
      final size = paper == '유지' ? (landscape == (original.width > original.height)
        ? original : original.flipped) : _paperSize(paper, landscape);
      final previewScale = math.min(84 / size.width, 65 / size.height);
      final previewWidth = size.width * previewScale;
      final previewHeight = size.height * previewScale;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          height: 82,
          alignment: Alignment.center,
          decoration: BoxDecoration(border: Border.all(color: outline),
            borderRadius: BorderRadius.circular(6)),
          child: Container(
            width: previewWidth, height: previewHeight, alignment: Alignment.center,
            decoration: BoxDecoration(color: Color(color), border: Border.all(color: outline),
              borderRadius: BorderRadius.circular(3)),
            child: Text(paper == '유지' ? '원본' : paper, style: TextStyle(fontSize: 11,
              color: Color(color).computeLuminance() < .35 ? Colors.white : graphite)),
          ),
        ),
        const SizedBox(height: 6),
        _segments('크기', paper, const [('유지', '원본'), ('A4', 'A4'), ('A5', 'A5'), ('16:9', '16:9')],
          (value) => update(() { paper = value; if (value == '16:9') landscape = true; })),
        _segments('방향', landscape, const [(false, '세로'), (true, '가로')],
          (value) => update(() { landscape = value; rotatePaper = true; })),
        const Text('용지 색상', style: TextStyle(fontSize: 12)),
        _swatches(_paperColors, color, (value) { if (context.mounted) update(() => color = value); }),
        ExpansionTile(
          tilePadding: EdgeInsets.zero, dense: true, title: const Text('용지 옵션'),
          children: [
            DropdownButtonFormField<BackgroundKind>(initialValue: background,
              decoration: const InputDecoration(labelText: '배경'),
              items: [for (final item in BackgroundKind.values)
                DropdownMenuItem(value: item, child: Text(backgroundNames[item.index]))],
              onChanged: (value) { if (value != null) update(() => background = value); }),
            const SizedBox(height: 8),
            DropdownButtonFormField<TextLayout>(initialValue: layout,
              decoration: const InputDecoration(labelText: '텍스트 레이아웃'),
              items: [for (final item in TextLayout.values) DropdownMenuItem(value: item,
                child: Text(['자유 텍스트 상자', '제목 + 본문', '본문만', '2단 본문'][item.index]))],
              onChanged: (value) { if (value != null) update(() => layout = value); }),
            _segments('맞춤', fill, const [(false, '비율 유지'), (true, '채우기')],
              (value) => update(() => fill = value)),
          ],
        ),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          FilledButton.tonal(style: tonalActionStyle(context), onPressed: () => apply(false), child: const Text('현재 페이지')),
          const SizedBox(width: 7),
          FilledButton(onPressed: () => apply(true), child: const Text('전체 페이지')),
        ]),
      ]);
    });
    if (anchor != null) {
      _paperControls = controls;
      _toggleFilter('paper', anchor, side);
      return;
    }
    setState(() {
      _paperReturnToExpandedPages = openPanel == 'manage' ? pagesExpanded : null;
      _paperControls = controls;
      openPanel = 'paper';
      pagesExpanded = false;
    });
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


class _ViewButtonPress extends StatefulWidget {
  const _ViewButtonPress({required this.child});
  final Widget child;

  @override
  State<_ViewButtonPress> createState() => _ViewButtonPressState();
}

class _ViewButtonPressState extends State<_ViewButtonPress> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => setState(() => _pressed = true),
    onPointerUp: (_) => setState(() => _pressed = false),
    onPointerCancel: (_) => setState(() => _pressed = false),
    child: TweenAnimationBuilder<double>(
      tween: Tween(end: _pressed ? .94 : 1.0),
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : Duration(milliseconds: _pressed ? 70 : 210),
      curve: _pressed ? Curves.easeOut : Curves.easeOutBack,
      builder: (context, scale, child) => Transform.scale(scale: scale, transformHitTests: false, child: child),
      child: widget.child,
    ),
  );
}

class _ToolPressFeedback extends StatefulWidget {
  const _ToolPressFeedback({required this.radius, required this.border, required this.child,
    this.onTap, this.onDoubleTap, this.onLongPress});

  final BorderRadius radius;
  final Color border;
  final Widget child;
  final VoidCallback? onTap, onDoubleTap, onLongPress;

  @override
  State<_ToolPressFeedback> createState() => _ToolPressFeedbackState();
}

class _ToolPressFeedbackState extends State<_ToolPressFeedback> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: widget.radius,
    onTap: widget.onTap, onDoubleTap: widget.onDoubleTap, onLongPress: widget.onLongPress,
    onHighlightChanged: (pressed) => setState(() => _pressed = pressed),
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    child: Stack(children: [
      widget.child,
      Positioned.fill(child: IgnorePointer(child: AnimatedOpacity(
        duration: Duration(milliseconds: _pressed ? 40 : 160),
        opacity: _pressed ? 1 : 0,
        child: DecoratedBox(decoration: BoxDecoration(
          borderRadius: widget.radius, border: Border.all(color: widget.border, width: 1.5),
        )),
      ))),
    ]),
  );
}

class _OpacityTrack extends CustomPainter {
  const _OpacityTrack(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(rect, const Radius.circular(4)));
    canvas.drawRect(rect, Paint()..color = Colors.white);
    final gray = Paint()..color = const Color(0xffbfc4c8);
    for (var column = 0; column * 4 < size.width; column++) {
      for (var row = 0; row * 4 < size.height; row++) {
        if ((column + row).isOdd) canvas.drawRect(Rect.fromLTWH(column * 4.0, row * 4.0, 4, 4), gray);
      }
    }
    canvas.drawRect(rect, Paint()..shader = LinearGradient(colors: [
      color.withValues(alpha: 1), color.withValues(alpha: 0),
    ]).createShader(rect));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OpacityTrack oldDelegate) => oldDelegate.color != color;
}

class _HorizontalToolStrip extends StatefulWidget {
  const _HorizontalToolStrip({super.key, required this.storageKey, required this.contentWidth,
    required this.children, required this.onEdge, required this.edgeTool, required this.cellExtent,
    required this.edgeEntry, required this.entryFromEnd, this.axis = Axis.horizontal});
  final PageStorageKey storageKey;
  final double contentWidth;
  final Axis axis;
  final ValueChanged<int> onEdge;
  final Widget? Function(int) edgeTool;
  final double cellExtent;
  final bool edgeEntry, entryFromEnd;
  final List<Widget> children;

  @override
  State<_HorizontalToolStrip> createState() => _HorizontalToolStripState();
}

class _HorizontalToolStripState extends State<_HorizontalToolStrip> {
  late final scroll = ScrollController(keepScrollOffset: !widget.edgeEntry);

  @override
  void initState() {
    super.initState();
    if (widget.edgeEntry && widget.entryFromEnd) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
      });
    }
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  double _edge = 0;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final horizontal = widget.axis == Axis.horizontal;
    final viewport = horizontal ? box.maxWidth : box.maxHeight;
    final child = NotificationListener<ScrollNotification>(
      onNotification: (event) {
        if (event.depth != 0) return false;
        if (event is OverscrollNotification && event.dragDetails != null) {
          final direction = event.overscroll.sign.toInt();
          if (widget.edgeTool(direction) != null) setState(() {
            if (_edge.sign != event.overscroll.sign) _edge = 0;
            _edge += event.overscroll;
          });
        } else if (event is ScrollUpdateNotification && event.dragDetails != null && _edge != 0) {
          setState(() => _edge = 0);
        } else if (event is ScrollEndNotification && _edge != 0) {
          final distance = _edge;
          setState(() => _edge = 0);
          if (distance.abs() >= 36) widget.onEdge(distance.sign.toInt());
        }
        return false;
      },
      child: SingleChildScrollView(
        key: widget.storageKey, controller: scroll, scrollDirection: widget.axis,
        physics: const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
        child: horizontal
          ? ConstrainedBox(constraints: BoxConstraints(minWidth: viewport),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: widget.children))
          : Column(children: widget.children),
      ),
    );
    final reveal = _edge.clamp(-widget.cellExtent, widget.cellExtent);
    final incoming = reveal == 0 ? null : widget.edgeTool(reveal.sign.toInt());
    return ClipRect(child: Stack(children: [
      Transform.translate(offset: horizontal ? Offset(-reveal, 0) : Offset(0, -reveal), child: child),
      if (incoming != null)
        Positioned(
          left: horizontal ? (reveal > 0 ? viewport - reveal : -widget.cellExtent - reveal) : 0,
          top: horizontal ? 0 : (reveal > 0 ? viewport - reveal : -widget.cellExtent - reveal),
          child: ExcludeSemantics(child: IgnorePointer(child: incoming)),
        ),
      if (horizontal && widget.contentWidth > viewport)
      Positioned.fill(child: IgnorePointer(child: ListenableBuilder(listenable: scroll,
        builder: (context, _) {
          final before = scroll.positions.length == 1 ? scroll.position.pixels : 0.0;
          final after = widget.contentWidth - viewport - before;
          return Row(mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (final (left, remaining) in [(true, before), (false, after)])
              Opacity(opacity: (remaining / 18).clamp(0.0, 1.0), child: Container(
                width: 12, decoration: BoxDecoration(gradient: LinearGradient(
                  colors: left
                    ? [Theme.of(context).colorScheme.surface, Colors.transparent]
                    : [Colors.transparent, Theme.of(context).colorScheme.surface],
                )),
              )),
            ],
          );
        },
      ))),
    ]));
  });

}

class _InkSample extends StatefulWidget {
  const _InkSample({ required this.controller, required this.tool, required this.color,
    required this.width, required this.pressure, required this.opacity});
  final WorkspaceController controller;
  final InkTool tool;
  final Color color;
  final double width, opacity;
  final int pressure;

  @override
  State<_InkSample> createState() => _InkSampleState();
}

class _InkSampleState extends State<_InkSample> {
  final strokes = <List<InkPoint>>[];
  int? pointer;
  Size extent = Size.zero;

  bool get _highlighter => widget.tool == InkTool.highlighter;
  String get _key => _highlighter ? 'highlighterTrialStrokes' : 'penTrialStrokes';

  @override
  void initState() {
    super.initState();
    final saved = widget.controller.settings[_key];
    if (saved is List) {
      for (final raw in saved.whereType<List>()) {
        final stroke = <InkPoint>[];
        for (final point in raw.whereType<List>()) {
          if (point.length == 5 && point.every((v) => v is num)) {
            stroke.add(InkPoint(
              (point[0] as num).toDouble(), (point[1] as num).toDouble(),
              (point[2] as num).toDouble(), (point[3] as num).toInt(), (point[4] as num).toDouble()));
          }
        }
        if (stroke.isNotEmpty) strokes.add(stroke);
      }
    }
  }

  void _point(PointerEvent event) {
    if (extent.isEmpty || strokes.isEmpty || strokes.last.length >= 800) return;
    final pressure = event.pressureMax > event.pressureMin
        ? ((event.pressure - event.pressureMin) / (event.pressureMax - event.pressureMin)).clamp(.05, 1.0)
        : .5;
    strokes.last.add(InkPoint(
      (event.localPosition.dx / extent.width).clamp(0.0, 1.0),
      (event.localPosition.dy / extent.height).clamp(0.0, 1.0),
      pressure, event.timeStamp.inMilliseconds, event.tilt));
  }

  void _save() => widget.controller.setting(_key, [
    for (final stroke in strokes)
      [for (final p in stroke) [p.x, p.y, p.p, p.t, p.tilt]],
  ]);

  @override
  Widget build(BuildContext context) => SizedBox(height: 54,
    child: LayoutBuilder(builder: (context, box) {
      extent = box.biggest;
      return Stack(children: [
        Positioned.fill(child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (event) {
            if (pointer != null) return;
            setState(() {
              pointer = event.pointer;
              if (strokes.length >= 24) strokes.removeAt(0);
              strokes.add([]);
              _point(event);
            });
          },
          onPointerMove: (event) { if (pointer == event.pointer) setState(() => _point(event)); },
          onPointerUp: (event) {
            if (pointer != event.pointer) return;
            pointer = null;
            _save();
          },
          onPointerCancel: (event) {
            if (pointer != event.pointer) return;
            setState(() { pointer = null; strokes.removeLast(); });
          },
          child: CustomPaint(painter: _StrokePreview([
            for (final stroke in strokes)
              InkStroke(tool: widget.tool, color: widget.color.toARGB32(), width: widget.width,
                pressure: widget.pressure, opacity: widget.opacity,
                points: [
                  for (final p in stroke)
                    InkPoint(p.x * extent.width, p.y * extent.height, p.p, p.t, p.tilt),
                ]),
          ], _highlighter ? widget.color.withValues(alpha: widget.opacity) : null,
            Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 16, color: graphite,
              fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily ?? 'sans-serif')
              ?? const TextStyle(fontSize: 16, color: graphite))),
        )),
        if (strokes.isEmpty && !_highlighter)
          Center(child: IgnorePointer(child: Text('시험 필기',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: graphite)))),
        if (strokes.isNotEmpty)
          Positioned(right: 0, top: 0, child: IconButton(tooltip: '시험 필기 지우기',
            icon: const Icon(Icons.close, color: graphite, size: 17),
            onPressed: () {
              if (pointer != null) return;
              setState(strokes.clear);
              _save();
            })),
      ]);
    }));
}

class _StrokePreview extends CustomPainter {
  final List<InkStroke> strokes;
  final Color? highlight;
  final TextStyle labelStyle;
  const _StrokePreview(this.strokes, this.highlight, this.labelStyle);

  @override
  void paint(Canvas canvas, Size size) {
    final paper = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(6));
    canvas.clipRRect(paper);
    canvas.drawRRect(paper, Paint()..color = const Color(0xfff7f7f8));
    final tint = highlight;
    if (tint != null) {
      final text = TextPainter(
        text: TextSpan(text: '안녕하세요, 282Hz입니다', style: labelStyle),
        textDirection: TextDirection.ltr, maxLines: 1,
      )..layout(maxWidth: size.width);
      final origin = Offset((size.width - text.width) / 2, (size.height - text.height) / 2);
      if (strokes.isEmpty) {
        canvas.drawRect(origin & text.size, Paint()..color = tint);
      }
      for (final stroke in strokes) { InkPainter.drawStroke(canvas, stroke); }
      text.paint(canvas, origin);
      text.dispose();
    } else {
      for (final stroke in strokes) { InkPainter.drawStroke(canvas, stroke); }
    }
  }

  @override
  bool shouldRepaint(covariant _StrokePreview old) => true;
}
