import 'dart:ui' show AppExitResponse;
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/theme.dart';
import '../../core/document_text.dart';
import '../../core/ids.dart';
import '../../core/image_tasks.dart';
import '../../core/document_layout.dart';
import '../../models/workspace.dart';
import '../../services/pdf_service.dart';
import '../../services/ocr_service.dart';
import '../../services/transfer_service.dart';
import '../../services/workspace_controller.dart';
import '../../widgets/panels.dart';
import '../../widgets/metal.dart';
import '../../widgets/document_tools.dart';
import '../../widgets/workspace_layout.dart';
import '../document/b_panel.dart';
import '../document/document_view.dart';
import '../document/equation_editor.dart';
import '../document/page_surface.dart';
import '../document/text_table_editor.dart';
import '../mindmap/mindmap_view.dart';
import '../presentation/presentation_view.dart';
import 'figure_layer.dart';
import 'reference_window.dart';

typedef _ToolControl = ({
  String id,
  String label,
  Widget? body,
  VoidCallback? action,
});

class WorkspaceScreen extends StatefulWidget {
  final WorkspaceController controller;
  final PdfService? pdf;
  const WorkspaceScreen({super.key, required this.controller, this.pdf});
  @override
  State<WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends State<WorkspaceScreen>
    with WidgetsBindingObserver {
  WorkspaceController get c => widget.controller;
  TransferService? get transfer =>
      widget.pdf == null ? null : TransferService(c, widget.pdf!);
  bool immersive = false, presenting = false, busy = false, searching = false;
  bool _previewTransition = false;
  final _toolScroll = ScrollController();
  final _pageScroll = ScrollController();
  final _pageDragging = ValueNotifier(false);
  final _workspaceStack = GlobalKey();
  String? _expandedTool;
  ({String id, String? page})? _selectedOptions;
  ({String id, Rect anchor, double viewportWidth})? _filter;
  String? _toolDocument;
  static const _escape = SingleActivator(LogicalKeyboardKey.escape);
  WorkspaceLayout _layout = WorkspaceLayout(Size.zero);
  final mapView = GlobalKey<MindmapViewState>();
  ({String document, Rect icon})? _opening;
  int _openGeneration = 0;
  bool pagesExpanded = false;
  ({String? document, String? folder, Object? camera, Object? free})?
  newTabReturn;
  final documentViews = <String, GlobalKey<DocumentViewState>>{};
  bool includeBackground = true, includeInk = true, convertingFile = false;
  bool _exportBackup = false;
  String exportFormat = 'PDF';
  double exportWidth = 1800;
  String query = '', busyLabel = '';
  String? openPanel, referenceId;
  Widget? _paperControls;
  bool? _paperReturnToExpandedPages;
  final searchInput = TextEditingController();
  List<({WorkspaceNode node, NotePage? page, String text, Rect? rect})>
  results = [];
  int searchGeneration = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    c.session['laser'] = false;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    searchInput.dispose();
    _toolScroll.dispose();
    _pageScroll.dispose();
    _pageDragging.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      c.commitInlineText?.call();
      c.pendingBodyEditor = null;
    }
    if (state != AppLifecycleState.resumed) c.flush();
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    c.commitInlineText?.call();
    await c.flush();
    return AppExitResponse.exit;
  }

  bool _keyboardWasVisible = false;
  @override
  void didChangeMetrics() {
    final visible = View.of(context).viewInsets.bottom > 0;
    if (_keyboardWasVisible && !visible && !c.inlineFormatting) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) c.commitInlineText?.call();
      });
    }
    _keyboardWasVisible = visible;
  }

  @override
  void didHaveMemoryPressure() {
    widget.pdf?.trim();
    PaintingBinding.instance.imageCache.clear();
  }

  Future<void> run(String label, Future<void> Function() action) async {
    setState(() {
      busy = true;
      busyLabel = label;
    });
    try {
      await action();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$label 실패: $e'),
            duration: const Duration(seconds: 6),
          ),
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      if (_toolDocument != c.activeId) {
        _toolDocument = c.activeId;
        _expandedTool = null;
        _selectedOptions = null;
        _filter = null;
        c.inlineFormatting = false;
      }
      if (_selectedOptions case final options?
          when options.page != c.page?.id || !_canUseTool(options.id)) {
        _selectedOptions = null;
        _filter = null;
        c.inlineFormatting = false;
      }
      if (c.inDocuments) newTabReturn = null;
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (_filter != null) {
            _closeAdjustment();
          } else if (_selectedOptions != null) {
            _closeFilter();
          } else if (openPanel != null) {
            if (pagesExpanded) {
              setState(() => pagesExpanded = false);
            } else {
              _closePanel();
            }
          } else if (searching) {
            if (FocusScope.of(context).hasFocus &&
                MediaQuery.viewInsetsOf(context).bottom > 0) {
              FocusManager.instance.primaryFocus?.unfocus();
            } else {
              _toggleSearch();
            }
          } else if (c.inlineText != null) {
            c.commitInlineText?.call();
          } else if (immersive || presenting) {
            if (presenting) c.state('laser', false);
            setState(() {
              immersive = false;
              presenting = false;
            });
          } else if (newTabReturn != null) {
            _cancelNewTab();
          } else if (c.inDocuments || c.folderId != null) {
            if (!c.inDocuments || !c.clearDocumentSelection())
              _openFolders(root: true);
          } else {
            _confirmExit();
          }
        },
        child: Scaffold(
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, viewport) {
                final media = MediaQuery.sizeOf(context);
                _layout = WorkspaceLayout(
                  Size(
                    viewport.maxWidth,
                    math.min(
                      media.height,
                      viewport.maxHeight +
                          MediaQuery.viewInsetsOf(context).bottom,
                    ),
                  ),
                  toolSize: number(c.settings['toolSize'], 48),
                  textScale: MediaQuery.textScalerOf(context).scale(14) / 14,
                );
                final name = openPanel;
                final side =
                    c.settings['portraitSideTools'] == true &&
                    media.shortestSide >= 600;
                final left = c.leftHand;
                final documentPanel = name != null;
                final stack = Stack(
                  key: _workspaceStack,
                  children: [
                    Column(
                      children: [
                        if (!presenting && !immersive) _header(),
                        if (!presenting && !immersive) _tabs(),
                        if (c.saveError != null && !immersive)
                          MaterialBanner(
                            content: Text(c.saveError!),
                            actions: [
                              TextButton(
                                onPressed: c.flush,
                                child: const Text('다시 저장'),
                              ),
                            ],
                          ),
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, box) {
                              final tools =
                                  !presenting && !searching && !immersive;
                              final document = c.inDocuments;
                              final dockSide = side && !document;
                              final inset = _layout.rail + _layout.edge * 2;
                              final fitVisible = document
                                  ? _documentCanFit
                                  : c.data.nodes.isNotEmpty;
                              return MetalLinkTarget(
                                name: 'content',
                                child: ColoredBox(
                                  color: document
                                      ? context.toolBackground
                                      : Colors.transparent,
                                  child: Stack(
                                    children: [
                                      if (document &&
                                          _opening?.document == c.activeId)
                                        Positioned.fill(
                                          child: IgnorePointer(
                                            child: MindmapView(
                                              key: mapView,
                                              controller: c,
                                            ),
                                          ),
                                        ),
                                      Positioned.fill(
                                        key: const ValueKey(
                                          'workspace-content',
                                        ),
                                        child: presenting && c.active != null
                                            ? PresentationView(
                                                controller: c,
                                                pdf: widget.pdf,
                                                previewTransition:
                                                    _previewTransition,
                                                onExit: () {
                                                  c.state('laser', false);
                                                  setState(
                                                    () => presenting = false,
                                                  );
                                                },
                                              )
                                            : searching
                                            ? _searchResults()
                                            : document
                                            ? _documents(
                                                bottomOverlay: tools ? 100 : 0,
                                              )
                                            : MindmapView(
                                                key: mapView,
                                                controller: c,
                                                onOpenDocument: (id, icon) =>
                                                    _openFromMap(
                                                      id,
                                                      icon,
                                                      box.maxWidth -
                                                          (side ? inset : 0),
                                                    ),
                                              ),
                                      ),
                                      if (tools) ...[
                                        Positioned(
                                          key: const ValueKey('mini-b'),
                                          left: !dockSide || left
                                              ? (document ? 0 : _layout.edge)
                                              : null,
                                          right: !dockSide || !left
                                              ? (document ? 0 : _layout.edge)
                                              : null,
                                          top: dockSide ? 8 : null,
                                          bottom: dockSide
                                              ? null
                                              : document
                                              ? 0
                                              : _layout.edge,
                                          width: dockSide ? _layout.rail : null,
                                          child: Offstage(
                                            offstage: name != null,
                                            child: document
                                                ? _documentDock()
                                                : _folderRail(dockSide),
                                          ),
                                        ),
                                        if (document && name == null)
                                          Positioned(
                                            right: left ? null : 12,
                                            left: left ? 12 : null,
                                            bottom: _selectedOptions == null
                                                ? 56
                                                : 100,
                                            child: Material(
                                              color: context.toolSurface,
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              child: _documentShortcuts(),
                                            ),
                                          ),
                                        if (name == null &&
                                            fitVisible &&
                                            MediaQuery.viewInsetsOf(context)
                                                    .bottom ==
                                                0)
                                          Positioned(
                                            right: 12,
                                            top: 12,
                                            child: _fitButton(document),
                                          ),
                                      ],
                                      if (!presenting && !immersive)
                                        Positioned.fill(
                                          child: FigureLayer(
                                            controller: c,
                                            pdf: widget.pdf,
                                          ),
                                        ),
                                      if (c.data.documents.containsKey(
                                        referenceId,
                                      ))
                                        ReferenceWindow(
                                          key: ValueKey(referenceId),
                                          viewport: box.biggest,
                                          controller: c,
                                          pdf: widget.pdf,
                                          documentId: referenceId!,
                                          hidden: presenting || immersive,
                                          onClose: () => setState(
                                            () => referenceId = null,
                                          ),
                                        ),
                                      if (_selectedOptions case final options?
                                          when tools &&
                                              document &&
                                              name == null)
                                        Positioned(
                                          left: 12,
                                          right: 12,
                                          bottom: 59,
                                          child: _floatingToolControls(
                                            options.id,
                                          ),
                                        ),
                                      if (immersive)
                                        Positioned(
                                          left: left ? 12 : null,
                                          right: left ? null : 12,
                                          bottom: 12,
                                          child: FilledButton.tonalIcon(
                                            style: tonalActionStyle(context),
                                            onPressed: () => setState(
                                              () => immersive = false,
                                            ),
                                            icon: const Icon(
                                              Icons.fullscreen_exit,
                                              size: 18,
                                            ),
                                            label: const Text('확대 해제'),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                    if (!presenting &&
                        !searching &&
                        !immersive &&
                        documentPanel)
                      Positioned.fill(
                        child: DocumentToolPanel(
                          key: ValueKey((name, c.activeId)),
                          side: side,
                          left: left,
                          expanded: pagesExpanded,
                          onResize: (value) {
                            _closeFilter();
                            setState(() => pagesExpanded = value);
                          },
                          onClose: _closePanel,
                          scroll: name == 'tools' ? _toolScroll : _pageScroll,
                          dragging: _pageDragging,
                          child: name == 'tools'
                              ? _toolGrid()
                              : _panelContents(name, viewport.biggest),
                        ),
                      ),
                    if (_filter != null &&
                        _selectedOptions != null &&
                        !presenting &&
                        !immersive &&
                        !searching &&
                        c.inDocuments &&
                        name == null)
                      _filterPopup(viewport.biggest),
                    if (busy)
                      Positioned.fill(
                        child: AbsorbPointer(
                          child: ColoredBox(
                            color: Colors.black26,
                            child: Center(
                              child: Card(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const CircularProgressIndicator(),
                                      const SizedBox(height: 16),
                                      Text(busyLabel),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
                return CallbackShortcuts(
                  bindings: {
                    if (_selectedOptions != null || name != null)
                      _escape: () {
                        if (_filter != null) {
                          _closeAdjustment();
                        } else if (_selectedOptions != null) {
                          _closeFilter();
                        } else if (pagesExpanded) {
                          setState(() => pagesExpanded = false);
                        } else {
                          _closePanel();
                        }
                      },
                  },
                  child: Focus(autofocus: true, child: stack),
                );
              },
            ),
          ),
        ),
      );
    },
  );

  bool _confirmingExit = false;

  Future<void> _confirmExit() async {
    if (_confirmingExit) return;
    _confirmingExit = true;
    try {
      final approved = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('앱을 종료할까요?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('종료'),
            ),
          ],
        ),
      );
      if (approved != true || !mounted) return;
      await c.flush();
      if (mounted && c.saveError == null) await SystemNavigator.pop();
    } finally {
      _confirmingExit = false;
    }
  }

  void _toggleSearch() {
    setState(() {
      searching = !searching;
      openPanel = null;
      pagesExpanded = false;
    });
    if (!searching) {
      searchGeneration++;
      query = '';
      searchInput.clear();
    }
  }

  Widget _header() {
    final theme = Theme.of(context);
    final style = TextStyle(
      fontSize: _layout.pathFont,
      color: theme.colorScheme.onSurface,
    );
    Widget action(String label, IconData icon, VoidCallback? callback) =>
        Builder(
          builder: (buttonContext) => IconButton(
            tooltip: label,
            iconSize: 21,
            padding: EdgeInsets.zero,
            style: IconButton.styleFrom(
              minimumSize: const Size(36, 36),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            onPressed: callback == null
                ? null
                : () => MetalConnections.activate(buttonContext, callback),
            icon: Icon(icon),
          ),
        );
    return Material(
      color: theme.colorScheme.surface,
      child: SizedBox(
        height: _layout.header,
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 12),
                child: searching
                    ? TextField(
                        controller: searchInput,
                        autofocus: true,
                        style: style,
                        onChanged: _search,
                        decoration: InputDecoration(
                          hintText: '검색',
                          hintStyle: style,
                          filled: false,
                          isCollapsed: true,
                          contentPadding: EdgeInsets.zero,
                          border: InputBorder.none,
                        ),
                      )
                    : _breadcrumb(style),
              ),
            ),
            action(
              '실행 취소',
              Icons.undo,
              c.inDocuments
                  ? (c.canUndo ? c.undo : null)
                  : (c.canUndoMap ? c.undoMap : null),
            ),
            action(
              '다시 실행',
              Icons.redo,
              c.inDocuments
                  ? (c.canRedo ? c.redo : null)
                  : (c.canRedoMap ? c.redoMap : null),
            ),
            action(
              searching ? '검색 종료' : '검색',
              searching ? Icons.close : Icons.search,
              _toggleSearch,
            ),
            action('공유', Icons.ios_share, _export),
            action('설정', Icons.settings_outlined, _settings),
          ],
        ),
      ),
    );
  }

  Widget _breadcrumb(TextStyle style) {
    final folders = <WorkspaceNode>[];
    var id = c.inDocuments
        ? c.data.nodes
              .where((n) => n.documentId == c.activeId)
              .firstOrNull
              ?.parentId
        : c.folderId;
    final seen = <String>{};
    while (id != null && seen.add(id)) {
      final node = c.node(id);
      if (node == null) break;
      folders.insert(0, node);
      id = node.parentId;
    }
    return Row(
      children: [
        Tooltip(
          message: '전체',
          child: InkWell(
            onTap: () => _openFolders(root: true),
            child: const Padding(
              padding: EdgeInsets.only(right: 4),
              child: AlignLogo(),
            ),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            reverse: true,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (index, folder) in folders.indexed) ...[
                  const Icon(Icons.chevron_right, size: 14),
                  InkWell(
                    onTap: () {
                      _closePanel();
                      c.focusFolder(folder.id);
                    },
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 140),
                      child: Text(
                        '${folder.emoji.isEmpty ? '' : '${folder.emoji} '}${folder.name}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style.copyWith(
                          fontWeight: index == folders.length - 1
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  void _openFolders({bool root = false}) {
    _openGeneration++;
    _opening = null;
    c.commitInlineText?.call();
    setState(() {
      openPanel = null;
      pagesExpanded = false;
      newTabReturn = null;
    });
    if (root) {
      c.focusFolder(null);
    } else {
      c.state('documents', false);
    }
  }

  void _startNewTab() {
    if (newTabReturn != null) return;
    setState(() {
      newTabReturn = (
        document: c.inDocuments ? c.activeId : null,
        folder: c.folderId,
        camera: c.session['camera'],
        free: c.session['freeExplore'],
      );
      openPanel = null;
      pagesExpanded = false;
    });
    c.focusFolder(null);
  }

  void _cancelNewTab() {
    final previous = newTabReturn;
    if (previous == null) return;
    setState(() => newTabReturn = null);
    c.session.addAll({
      'folder': previous.folder,
      'camera': previous.camera,
      'freeExplore': previous.free,
    });
    if (previous.document != null && c.tabs.contains(previous.document)) {
      c.openDocument(previous.document!);
    } else {
      c.changed();
    }
  }

  Widget _tabs() {
    final scheme = Theme.of(context).colorScheme;
    Widget frame(
      Widget child, {
      required bool active,
      bool candidate = false,
    }) => DecoratedBox(
      decoration: BoxDecoration(
        color: active ? scheme.surface : scheme.surface.withValues(alpha: .64),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(7)),
        border: Border(
          bottom: BorderSide(
            color: active || candidate ? alignGold : scheme.outlineVariant,
            width: active ? 2 : 1,
          ),
        ),
      ),
      child: child,
    );
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) =>
          referenceId != null && details.data == 'reference:$referenceId',
      onAcceptWithDetails: (_) {
        final id = referenceId;
        if (id == null) return;
        setState(() => referenceId = null);
        c.openDocument(id);
      },
      builder: (context, _, _) => SizedBox(
        height: _layout.tabs,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 3, 8, 0),
          child: Row(
            children: [
              frame(
                IconButton(
                  tooltip: '폴더 홈',
                  onPressed: _openFolders,
                  padding: EdgeInsets.zero,
                  constraints: BoxConstraints.tightFor(
                    width: _layout.tabs - 2,
                    height: _layout.tabs - 3,
                  ),
                  icon: Icon(Icons.folder_outlined, size: _layout.headerIcon),
                ),
                active: !c.inDocuments && newTabReturn == null,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final id in c.tabs)
                      Padding(
                        key: ValueKey(('document-tab', id)),
                        padding: const EdgeInsets.only(right: 4),
                        child: DragTarget<String>(
                          onWillAcceptWithDetails: (details) =>
                              details.data != id &&
                              c.tabs.contains(details.data),
                          onAcceptWithDetails: (details) =>
                              c.reorderTab(details.data, id),
                          builder: (context, candidates, _) =>
                              LongPressDraggable<String>(
                                delay: Duration(
                                  milliseconds:
                                      Theme.of(context).platform ==
                                          TargetPlatform.windows
                                      ? 0
                                      : 400,
                                ),
                                data: id,
                                dragAnchorStrategy: pointerDragAnchorStrategy,
                                feedback: Material(
                                  color: alignGold,
                                  borderRadius: BorderRadius.circular(8),
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Text(c.data.documents[id]!.title),
                                  ),
                                ),
                                child: frame(
                                  InkWell(
                                    onTap: () {
                                      _closePanel();
                                      c.openDocument(id);
                                    },
                                    onSecondaryTap: () => _renameDocument(id),
                                    child: Container(
                                      constraints: const BoxConstraints(
                                        minWidth: 102,
                                        maxWidth: 180,
                                      ),
                                      padding: const EdgeInsets.only(left: 8),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.description_outlined,
                                            size: 16,
                                          ),
                                          const SizedBox(width: 5),
                                          Flexible(
                                            child: Text(
                                              c.data.documents[id]!.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: _layout.tablet
                                                    ? 14
                                                    : 12,
                                              ),
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: '탭 닫기',
                                            onPressed: () {
                                              _closePanel();
                                              c.closeDocument(id);
                                            },
                                            constraints:
                                                const BoxConstraints.tightFor(
                                                  width: 34,
                                                  height: 34,
                                                ),
                                            padding: EdgeInsets.zero,
                                            icon: const Icon(
                                              Icons.close,
                                              size: 16,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  active: c.inDocuments && c.activeId == id,
                                  candidate: candidates.isNotEmpty,
                                ),
                              ),
                        ),
                      ),
                  ],
                ),
              ),
              if (newTabReturn != null)
                frame(
                  Row(
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(left: 10),
                        child: Text('새 탭'),
                      ),
                      IconButton(
                        tooltip: '새 탭 닫기',
                        onPressed: _cancelNewTab,
                        icon: const Icon(Icons.close, size: 16),
                      ),
                    ],
                  ),
                  active: true,
                )
              else
                IconButton(
                  tooltip: '탭 추가',
                  onPressed: () => MetalConnections.activate(
                    context,
                    _startNewTab,
                    target: 'content',
                  ),
                  icon: const Icon(Icons.add, size: 20),
                ),
            ],
          ),
        ),
      ),
    );
  }

  bool get _documentCanFit {
    final matrix = (c.session['zoom'] as Map?)?[c.activeId] as List?;
    if (matrix == null || matrix.length != 16) return false;
    return ((matrix[0] as num) - 1).abs() > .01 ||
        (matrix[12] as num).abs() > 2;
  }

  Widget _fitButton(bool document) => Builder(
    builder: (buttonContext) => Material(
      color: Theme.of(context).colorScheme.surface.withValues(alpha: .26),
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: SizedBox.square(
        dimension: 44,
        child: IconButton(
          tooltip: document ? '너비 맞춤' : '전체 보기',
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            minimumSize: const Size(44, 44),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          onPressed: () => MetalConnections.activate(buttonContext, () {
            if (document) {
              documentViews[c.activeId]?.currentState?.fitWidth();
            } else {
              mapView.currentState?.fitAll();
            }
          }, target: 'content'),
          icon: const Icon(Icons.fit_screen_outlined, size: 24),
        ),
      ),
    ),
  );

  Future<void> _renameDocument(String id) async {
    final node = c.data.nodes
        .where((node) => node.documentId == id)
        .firstOrNull;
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
      final width =
          DocumentView.pageWidth(viewportWidth, _layout.tablet) *
          (page.quarterTurns.isOdd ? page.width / page.height : 1) *
          MediaQuery.devicePixelRatioOf(context);
      try {
        final bytes = await widget.pdf!.render(page, width: width);
        if (!mounted ||
            _openGeneration != division ||
            c.inDocuments ||
            c.folderId != folder)
          return;
        if (bytes != null) {
          await precacheImage(MemoryImage(bytes), context);
        } else {
          animate = false;
        }
      } catch (_) {
        animate = false;
      }
    }
    if (!mounted ||
        _openGeneration != division ||
        c.inDocuments ||
        c.folderId != folder)
      return;
    _opening = animate ? (document: id, icon: icon) : null;
    c.openDocument(id);
  }

  Widget _documents({required double bottomOverlay}) {
    final split = c.session['split'] as String?;
    final storedPair = List<String>.from(c.session['splitPair'] ?? []);
    final hasSplit =
        storedPair.length == 2 &&
        storedPair.every(c.data.documents.containsKey);
    documentViews.removeWhere(
      (id, _) => !c.tabs.contains(id) && !storedPair.contains(id),
    );
    Widget pane(String id) => DocumentView(
      key: documentViews.putIfAbsent(id, GlobalKey<DocumentViewState>.new),
      controller: c,
      pdf: widget.pdf,
      documentId: id,
      bottomOverlay: bottomOverlay,
      openingOrigin: _opening?.document == id ? _opening?.icon : null,
      onOpeningComplete: () {
        if (mounted && _opening?.document == id)
          setState(() => _opening = null);
      },
    );
    return LayoutBuilder(
      builder: (context, box) => DragTarget<String>(
        onWillAcceptWithDetails: (d) => c.data.documents.containsKey(d.data),
        onAcceptWithDetails: (d) {
          final local =
              (context.findRenderObject() as RenderBox?)?.globalToLocal(
                d.offset,
              ) ??
              Offset.zero;
          if ((d.data == c.activeId ||
                  local.dx > box.maxWidth * .28 &&
                      local.dx < box.maxWidth * .72) &&
              local.dy > box.maxHeight * .22 &&
              local.dy < box.maxHeight * .78) {
            setState(() => referenceId = d.data);
            return;
          }
          c.session['splitVertical'] =
              local.dy < box.maxHeight * .22 || local.dy > box.maxHeight * .78;
          c.session['split'] = d.data;
          c.session['splitPair'] = [c.activeId!, d.data];
          c.changed();
        },
        builder: (context, candidates, rejected) {
          if (!hasSplit)
            return Stack(
              children: [
                Positioned.fill(child: pane(c.activeId!)),
                if (candidates.isNotEmpty)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(color: photoYellow, width: 8),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          final vertical = c.session['splitVertical'] == true,
              ratio = (c.session['splitRatio'] as num?)?.toDouble() ?? .5;
          // Keep the two visible documents stable when the pen activates either side.
          final pair = List<String>.from(
            c.session['splitPair'] ?? [c.activeId!, split!],
          );
          if (!pair.contains(c.activeId)) {
            pair[0] = c.activeId!;
            c.session['splitPair'] = pair;
          }
          final primary = pair[0], secondary = pair[1];
          final divider = GestureDetector(
            onDoubleTap: () {
              c.session.remove('split');
              c.session.remove('splitPair');
              c.changed();
            },
            onPanUpdate: (d) => c.state(
              'splitRatio',
              (ratio +
                      (vertical
                          ? d.delta.dy / box.maxHeight
                          : d.delta.dx / box.maxWidth))
                  .clamp(.2, .8),
            ),
            child: MouseRegion(
              cursor: vertical
                  ? SystemMouseCursors.resizeRow
                  : SystemMouseCursors.resizeColumn,
              child: Container(
                width: vertical ? null : 8,
                height: vertical ? 8 : null,
                color: opticalBlue.withValues(alpha: .45),
              ),
            ),
          );
          return Flex(
            direction: vertical ? Axis.vertical : Axis.horizontal,
            children: [
              Expanded(flex: (ratio * 1000).round(), child: pane(primary)),
              divider,
              Expanded(
                flex: ((1 - ratio) * 1000).round(),
                child: pane(secondary),
              ),
            ],
          );
        },
      ),
    );
  }

  bool? _returnToTools;
  void _closePanel() {
    _closeFilter();
    setState(() {
      final returnToPages = openPanel == 'paper'
          ? _paperReturnToExpandedPages
          : null;
      final returnToTools = openPanel == 'manage' || openPanel == 'script'
          ? _returnToTools
          : null;
      openPanel = returnToPages != null
          ? 'manage'
          : returnToTools != null
          ? 'tools'
          : null;
      pagesExpanded = returnToPages ?? returnToTools ?? false;
      if (returnToPages == null) _returnToTools = null;
      _paperControls = null;
      _paperReturnToExpandedPages = null;
    });
  }

  void _showPanel(String name) {
    _closeFilter();
    setState(() {
      if (name == 'manage' || name == 'script')
        _returnToTools = openPanel == 'tools' ? pagesExpanded : null;
      openPanel = name;
      if (_returnToTools == null || name == 'tools') pagesExpanded = false;
    });
  }

  void _selectTool(InkTool tool) {
    if (tool != InkTool.text) c.commitInlineText?.call();
    if (c.laser) c.state('laser', false);
    c.setTool(tool);
  }

  void _inkTool(InkTool group) {
    final selected = c.tool;
    _selectTool(
      c.toolGroup(selected) == group && selected != InkTool.underline
          ? selected
          : c.lastTool(group),
    );
  }

  Widget _folderRail(bool side) => SizedBox(
    height: 92,
    child: Material(
      color: context.toolStrip,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 18, 12, 6),
        child: Column(
          children: [
            SizedBox(
              height: 32,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final (label, icon, action)
                        in <(String, IconData, VoidCallback)>[
                          (
                            '새 폴더',
                            Icons.create_new_folder_outlined,
                            () => folderEditor(context, c),
                          ),
                          ('새 파일', Icons.note_add_outlined, _newDocument),
                          ('가져오기', Icons.file_open_outlined, _import),
                        ])
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: SizedBox(
                          width: 86,
                          child: Tooltip(
                            message: label,
                            child: MetalButton(
                              onTap: action,
                              label: label,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(icon, size: 14),
                                  const SizedBox(width: 4),
                                  Text(
                                    label,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(
              width: double.infinity,
              child: MetalRail(token: 'folder', parentX: 38, childX: 43),
            ),
            SizedBox(
              height: 32,
              child: Row(
                children: [
                  SizedBox(
                    width: 76,
                    child: MetalButton(
                      selected: true,
                      onTap: () => _showPanel('manage'),
                      child: const Center(
                        child: Text('폴더', style: TextStyle(fontSize: 12)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  List<String> get _visibleTools {
    final document = c.active!;
    final editableText =
        document.supportsSlides ||
        document.isPlainText ||
        document.isImage && c.inlineText != null;
    return [
      if (!document.isPlainText) ...['pen', 'highlighter', 'eraser', 'memo'],
      if (editableText) 'format',
      if (document.supportsSlides || document.isPlainText) ...['list', 'table'],
      if (!document.isPdf) 'insert',
      if (!document.isPlainText) 'shape',
      if (document.isImage || _selectedImage != null) 'image',
      if (!document.isPlainText) 'selection',
      if (document.isPdf || document.supportsSlides) 'pages',
      if (document.supportsSlides) 'script',
      if (document.isPdf || document.supportsSlides) 'effects',
    ];
  }

  static const _toolLabels = {
    'pen': '펜',
    'highlighter': '형광펜',
    'eraser': '지우개',
    'memo': '메모',
    'format': '서식',
    'paragraph': '문단',
    'letters': '글자',
    'list': '목록',
    'table': '표',
    'insert': '삽입',
    'shape': '도형',
    'image': '이미지 편집',
    'selection': '선택·이동',
    'pages': '쪽 관리',
    'script': '발표 대본',
    'effects': '애니메이션',
    'transition': '화면 전환',
    'object-effects': '개체 효과',
    'presentation': '발표',
    'view': '보기',
  };

  List<String> _childrenFor(String id) => switch (id) {
    'format' => const ['paragraph', 'letters'],
    'effects' => [
      'transition',
      if (c.active?.supportsSlides == true) 'object-effects',
    ],
    _ => const [],
  };

  InkTool? _inkToolFor(String id) => switch (id) {
    'pen' => InkTool.pen,
    'highlighter' => InkTool.highlighter,
    'eraser' => InkTool.eraser,
    'shape' => InkTool.shape,
    'selection' => InkTool.lasso,
    _ => null,
  };

  VoidCallback? _directToolAction(String id) {
    final ink = _inkToolFor(id);
    if (ink != null) return () => _inkTool(ink);
    return switch (id) {
      'memo' => _insertMemo,
      'pages' => () => _showPanel('manage'),
      'script' => () => _showPanel('script'),
      _ => null,
    };
  }

  bool _canUseTool(String id) =>
      !c.locked ||
      const {'pages', 'script', 'presentation', 'view'}.contains(id);

  Color get _menuGroupColor =>
      context.toolDark ? const Color(0xff3e3528) : const Color(0xfff1e8d2);

  Widget _toolbarTool(String id, {bool nested = false}) {
    final children = _childrenFor(id);
    final direct = _directToolAction(id);
    final ink = _inkToolFor(id);
    final hasOptions = !const {'memo', 'pages', 'script'}.contains(id);
    final label = _toolLabels[id]!;
    final enabled = _canUseTool(id);
    final selected =
        _expandedTool == id ||
        _selectedOptions?.id == id ||
        ink != null && c.toolGroup(c.tool) == ink;
    final dark = context.toolDark;
    final fill = nested
        ? selected
              ? (dark ? const Color(0xff6b5436) : const Color(0xffe7d5aa))
              : (dark ? const Color(0xff4b3e2d) : const Color(0xfff9f4e7))
        : selected
        ? (dark ? const Color(0xff9b784d) : const Color(0xffceb47a))
        : context.toolSurface;
    final foreground = nested
        ? (dark
              ? const Color(0xfff4d9a5)
              : selected
              ? const Color(0xff634719)
              : const Color(0xff806735))
        : selected
        ? const Color(0xff251b0e)
        : Theme.of(context).colorScheme.onSurface;

    void openOptions() {
      if (children.isNotEmpty) {
        _closeFilter();
        setState(() => _expandedTool = _expandedTool == id ? null : id);
      } else {
        if (ink != null) _inkTool(ink);
        _selectOptions(id);
      }
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Material(
        color: fill,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              selected: selected,
              child: TextButton(
                key: ValueKey('tool-$id'),
                style: TextButton.styleFrom(
                  foregroundColor: foreground,
                  minimumSize: const Size(0, 38),
                  padding: EdgeInsets.symmetric(horizontal: nested ? 10 : 11),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontSize: 13,
                    fontWeight: !nested || selected
                        ? FontWeight.w700
                        : FontWeight.w500,
                  ),
                ),
                onPressed: !enabled
                    ? null
                    : direct == null
                    ? openOptions
                    : () {
                        _closeFilter();
                        direct();
                      },
                child: Text(
                  '$label${hasOptions && direct == null ? ' ›' : ''}',
                  maxLines: 1,
                  softWrap: false,
                ),
              ),
            ),
            if (hasOptions && direct != null)
              IconButton(
                key: ValueKey('tool-$id-options'),
                tooltip: '$label 설정',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 30,
                  height: 38,
                ),
                color: foreground,
                onPressed: enabled ? openOptions : null,
                icon: const Icon(Icons.chevron_right, size: 17),
              ),
          ],
        ),
      ),
    );
  }

  static const _horizontalInputKinds = {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
  };

  Widget _documentDock() => TextFieldTapRegion(
    child: Material(
      color: context.toolStrip,
      child: SizedBox(
        key: const ValueKey('document-tool-dock'),
        height: 52,
        child: Row(
          children: [
            TextButton(
              key: const ValueKey('open-document-tools'),
              onPressed: () => _showPanel('tools'),
              child: const Text('전체 ›'),
            ),
            Expanded(
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context)
                    .copyWith(dragDevices: _horizontalInputKinds),
                child: SingleChildScrollView(
                  key: PageStorageKey(('document-tools', c.activeId)),
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final id in _visibleTools)
                        if (_expandedTool == id)
                          Container(
                            key: ValueKey('tool-group-$id'),
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: _menuGroupColor,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              children: [
                                _toolbarTool(id),
                                for (final child in _childrenFor(id))
                                  _toolbarTool(child, nested: true),
                              ],
                            ),
                          )
                        else
                          _toolbarTool(id),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _documentShortcuts() => Row(
    children: [
      if (c.active?.isPdf == true || c.active?.supportsSlides == true)
        _toolbarTool('presentation'),
      _toolbarTool('view'),
    ],
  );

  Widget _toolGrid() => Column(
    children: [
      Align(
        alignment: Alignment.centerRight,
        child: IconButton(
          tooltip: '닫기',
          onPressed: _closePanel,
          icon: const Icon(Icons.close, size: 18),
        ),
      ),
      Expanded(
        child: ListView(
          controller: _toolScroll,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          children: [
            for (final id in _visibleTools)
              if (_childrenFor(id).isEmpty)
                _toolListItem(id)
              else
                ExpansionTile(
                  key: ValueKey('all-tool-$id'),
                  title: Text(_toolLabels[id]!),
                  children: [
                    for (final child in _childrenFor(id))
                      _toolListItem(child, parent: id),
                  ],
                ),
          ],
        ),
      ),
    ],
  );

  Widget _toolListItem(String id, {String? parent}) => ListTile(
    key: ValueKey('all-tool-action-$id'),
    title: Text(_toolLabels[id]!),
    enabled: _canUseTool(id),
    onTap: () {
      _closePanel();
      if (parent != null) setState(() => _expandedTool = parent);
      final direct = _directToolAction(id);
      direct?.call();
      if (!const {'memo', 'pages', 'script'}.contains(id)) _selectOptions(id);
    },
  );

  void _selectOptions(String id) {
    if (_selectedOptions?.id == id) {
      _closeFilter();
      return;
    }
    _closeAdjustment();
    setState(() {
      _selectedOptions = (id: id, page: c.page?.id);
    });
  }

  void _toggleAdjustment(String id, BuildContext anchorContext) {
    if (_filter?.id == id) {
      _closeAdjustment();
      return;
    }
    final anchor = anchorContext.findRenderObject();
    final stack = _workspaceStack.currentContext?.findRenderObject();
    if (anchor is! RenderBox || stack is! RenderBox || !stack.hasSize) return;
    final origin = anchor.localToGlobal(Offset.zero, ancestor: stack);
    c.inlineFormatting = c.inlineText != null;
    setState(
      () => _filter = (
        id: id,
        anchor: origin & anchor.size,
        viewportWidth: stack.size.width,
      ),
    );
  }

  void _closeAdjustment() {
    if (_filter == null) return;
    setState(() => _filter = null);
    if (c.inlineFormatting) {
      c.inlineFormatting = false;
      c.focusInlineText?.call();
    }
  }

  void _closeFilter() {
    if (_selectedOptions == null) return;
    if (c.inlineFormatting) {
      c.inlineFormatting = false;
      c.focusInlineText?.call();
    }
    setState(() {
      _filter = null;
      _selectedOptions = null;
    });
  }

  Widget _floatingToolControls(String tool) => TextFieldTapRegion(
    child: ScrollConfiguration(
      behavior: ScrollConfiguration.of(context)
          .copyWith(dragDevices: _horizontalInputKinds),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (_) {
          if (_filter != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _closeAdjustment();
            });
          }
          return false;
        },
        child: SingleChildScrollView(
          key: ValueKey('floating-controls-$tool'),
          scrollDirection: Axis.horizontal,
          reverse: c.leftHand,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final item in _toolControls(tool))
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Builder(
                    builder: (anchor) {
                      final selected = _filter?.id == item.id;
                      return Semantics(
                        selected: selected,
                        child: Material(
                          elevation: 1,
                          color: selected
                              ? _menuGroupColor
                              : context.toolSurface,
                          borderRadius: BorderRadius.circular(9),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            key: ValueKey('c-$tool-${item.id}'),
                            onTap: item.action == null
                                ? () => _toggleAdjustment(item.id, anchor)
                                : () {
                                    _closeAdjustment();
                                    item.action!();
                                  },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              child: Text(
                                item.label,
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _filterPopup(Size size) {
    final filter = _filter!;
    final item = _toolControls(_selectedOptions!.id)
        .where((control) => control.id == filter.id)
        .firstOrNull;
    if (item == null) return const SizedBox.shrink();
    final width = math.min(320.0, math.max(0.0, size.width - 16));
    final bottom = (59 + filter.anchor.height + 6).clamp(
      0.0,
      math.max(0.0, size.height - 54),
    );
    final anchorLeft = c.leftHand
        ? filter.anchor.right + size.width - filter.viewportWidth - width
        : filter.anchor.left;
    final left = anchorLeft.clamp(8.0, math.max(8.0, size.width - width - 8));
    return Positioned(
      left: left.toDouble(),
      bottom: bottom.toDouble(),
      width: width,
      child: TextFieldTapRegion(
        child: Material(
          key: ValueKey('adjustment-${_selectedOptions!.id}-${item.id}'),
          color: context.toolSurface,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          elevation: 3,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: math.min(285, math.max(54, size.height - bottom - 8)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 12, right: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          item.label,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      IconButton(
                        tooltip: '닫기',
                        onPressed: _closeAdjustment,
                        icon: const Icon(Icons.close, size: 18),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: item.body!,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<_ToolControl> _toolControls(String id) {
    final ink = _inkToolFor(id);
    final tool = ink == null || c.toolGroup(c.tool) == ink
        ? c.tool
        : c.lastTool(ink);
    final color = ink == null
        ? c.color
        : c.inkOption(ink, 'color') as int? ?? c.color;
    final width = ink == null
        ? c.width
        : number(c.inkOption(ink, 'width'), c.width);
    void inkSetting(String key, Object value) =>
        c.setInkOption(ink!, key, value);
    _ToolControl control(String id, String label, List<Widget> children) => (
      id: id,
      label: label,
      action: null,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
    _ToolControl command(String id, String label, VoidCallback action) =>
        (id: id, label: label, body: null, action: action);
    Widget toggle(String label, String key, {bool defaultValue = false}) =>
        SwitchListTile(
          title: Text(label),
          value: c.settings[key] as bool? ?? defaultValue,
          onChanged: (value) => c.setting(key, value),
        );
    final pen = id == 'pen';
    final highlighter = id == 'highlighter';
    return switch (id) {
      'pen' || 'highlighter' => [
        if (pen)
          control('type', '종류', [
            _segments('종류', tool, [
              for (final type in WorkspaceController.penTools)
                (
                  type,
                  switch (type) {
                    InkTool.pen => '볼펜',
                    InkTool.brush => '붓펜',
                    _ => toolNames[type.index],
                  },
                ),
            ], (value) => inkSetting('tool', value.name)),
          ]),
        control('color', '색상', [
          _floatingSwatches(
            highlighter ? _highlightColors : _inkColors,
            color,
            (value) => inkSetting('color', value),
          ),
        ]),
        control('width', '두께', [
          if (highlighter)
            _segments('크기', c.settings['highlightAuto'] != false, const [
              (true, '글자 맞춤'),
              (false, '직접 지정'),
            ], (value) => c.setting('highlightAuto', value)),
          _slider(
            '굵기',
            width,
            1,
            40,
            (v) => inkSetting('width', v),
            unit: 'pt',
          ),
        ]),
        if (pen) ...[
          control('pressure', '필압', [
            _segments('필압', c.settings['penPressure'] as int? ?? 0, const [
              (0, '일정'),
              (1, '약'),
              (2, '보통'),
              (3, '강'),
            ], (value) => c.setting('penPressure', value)),
          ]),
          control('underline', '밑줄', [toggle('밑줄 자동 인식', 'autoUnderline')]),
        ],
        if (highlighter)
          control('opacity', '투명도', [
            _slider(
              '투명도',
              (1 - number(c.settings['highlightOpacity'], .4)) * 100,
              0,
              100,
              (value) => c.setting('highlightOpacity', 1 - value / 100),
              unit: '%',
            ),
          ]),
        control('preview', '미리보기', [
          _InkSample(
            controller: c,
            tool: tool,
            color: Color(color),
            width: width,
            pressure: pen ? c.settings['penPressure'] as int? ?? 0 : 0,
            opacity: highlighter
                ? number(c.settings['highlightOpacity'], .4)
                : 1,
          ),
        ]),
      ],
      'letters' => [
        control('font', '글꼴', [
          _segments(
            '글꼴',
            _textFormatValue('fontFamily') as String? ?? 'sans-serif',
            const [
              ('sans-serif', '고딕'),
              ('serif', '명조'),
              ('monospace', '고정 폭'),
            ],
            (v) => _setTextFormatting('fontFamily', v),
          ),
        ]),
        control('size', '크기', [
          _slider(
            '크기',
            number(_textFormatValue('textSize'), 18),
            8,
            72,
            (v) => _setTextFormatting('textSize', v),
            unit: 'pt',
          ),
        ]),
        control('style', '스타일', [
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final (key, label, icon) in const [
                ('textBold', '굵게', Icons.format_bold),
                ('textItalic', '기울임', Icons.format_italic),
                ('textUnderline', '밑줄', Icons.format_underlined),
                ('textStrike', '취소선', Icons.format_strikethrough),
              ])
                FilterChip(
                  avatar: Icon(icon, size: 16),
                  label: Text(label),
                  selected: _textFormatValue(key) == true,
                  onSelected: (value) => _setTextFormatting(key, value),
                ),
            ],
          ),
          TextButton(
            onPressed: c.inlineText == null
                ? null
                : () {
                    c.inlineText!.resetSelectedStyle();
                    c.changed(save: false);
                  },
            child: const Text('글자 서식 지우기'),
          ),
        ]),
        control('color', '색상', [
          _floatingSwatches(
            _inkColors,
            _textFormatValue('textColor') as int? ?? c.color,
            (v) => _setTextFormatting('textColor', v),
          ),
        ]),
        if (c.inlineText?.selection.isCollapsed != false)
          control('scope', '적용 범위', [
            _segments(
              '적용 범위',
              c.session['textScope'] as String? ?? 'page',
              const [('page', '이 페이지만'), ('document', '문서 전체')],
              (v) => c.state('textScope', v),
            ),
          ]),
      ],
      'paragraph' => [
        control('type', '문단 유형', [
          Wrap(
            children: [
              for (final (label, size, bold) in const [
                ('제목', 28.0, true),
                ('소제목', 22.0, true),
                ('본문', 18.0, false),
              ])
                TextButton(
                  onPressed: () => _applyParagraphStyle(size, bold),
                  child: Text(label),
                ),
            ],
          ),
        ]),
        control('align', '정렬', [
          _segments(
            '정렬',
            _textFormatValue('textAlign') as String? ?? 'left',
            const [('left', '왼쪽'), ('center', '가운데'), ('right', '오른쪽')],
            (v) => _setTextFormatting('textAlign', v),
          ),
        ]),
        control('spacing', '줄 간격', [
          _segments(
            '줄 간격',
            number(_textFormatValue('textLineHeight'), 1.35),
            const [(1.15, '좁게'), (1.35, '보통'), (1.6, '넓게')],
            (v) => _setTextFormatting('textLineHeight', v),
          ),
        ]),
        control('indent', '들여쓰기', [_lineOptions(indentOnly: true)]),
      ],
      'list' => [
        control('type', '목록 유형', [_lineOptions()]),
        control('indent', '들여쓰기', [_lineOptions(indentOnly: true)]),
      ],
      'table' => [
        control('cells', '표 편집', [_tableControls()]),
      ],
      'image' => [
        for (final (key, label) in const [
          ('crop', '자르기'),
          ('rotate', '회전'),
          ('flip', '뒤집기'),
          ('size', '크기'),
        ])
          control(key, label, [_imageControls(key)]),
      ],
      'transition' => [
        for (final (key, label) in const [
          ('type', '전환 효과'),
          ('speed', '속도'),
          ('preview', '미리보기'),
        ])
          control(key, label, [_transitionControls(key)]),
      ],
      'object-effects' => [
        for (final (key, label) in const [
          ('add', '효과 추가'),
          ('order', '효과 순서'),
          ('preview', '미리보기'),
        ])
          control(key, label, [_effectControls(key)]),
      ],
      'shape' => _shapeOptions(),
      'selection' => [
        control('type', '선택 유형', [
          _segments('선택', c.tool == InkTool.rectangleSelect, const [
            (false, '올가미'),
            (true, '사각형'),
          ], (v) => _selectTool(v ? InkTool.rectangleSelect : InkTool.lasso)),
        ]),
        control('partial', '부분 포함', [
          toggle('부분 포함', 'includePartialSelection', defaultValue: true),
        ]),
      ],
      'eraser' => [
        control('type', '지우기 유형', [
          _segments('지우기', c.settings['wholeEraser'] == true, const [
            (true, '획'),
            (false, '영역'),
          ], (v) => c.setting('wholeEraser', v)),
        ]),
        control('size', '크기', [
          _slider(
            '크기',
            width,
            1,
            40,
            (v) => inkSetting('width', v),
            unit: 'pt',
          ),
        ]),
        control('highlight', '형광펜만', [toggle('형광펜만', 'highlightEraser')]),
        control('return', '이전 도구로 복귀', [toggle('이전 도구로 복귀', 'returnToPen')]),
        control('clear', '전체 지우기', [
          TextButton(onPressed: _clearInk, child: const Text('전체 지우기')),
        ]),
      ],
      'insert' => [
        if (c.active?.supportsSlides == true) ...[
          command('image', '그림', _insertImage),
          command('equation', '수식', _insertEquation),
          command('file', '문서 파일', _insertFile),
        ],
        if (c.active?.isPlainText != true)
          command('text', '텍스트 상자', () {
            _closeFilter();
            _selectTool(InkTool.text);
          }),
        if (c.active?.isImage != true) ...[
          command('link', '링크', _insertLink),
          command(
            'date',
            '날짜/시간',
            () => _editTextContent((editor) {
              final now = DateTime.now();
              final date = MaterialLocalizations.of(context)
                  .formatCompactDate(now);
              editor.replaceSelection(
                '$date ${TimeOfDay.fromDateTime(now).format(context)}',
              );
            }, create: true),
          ),
        ],
      ],
      'view' => [
        if (c.active?.isPlainText != true)
          command('ocr', '글자 인식', _recognizePage),
        command(
          'fit',
          '화면 맞춤',
          () => documentViews[c.activeId]?.currentState?.fitWidth(),
        ),
        control('background', '배경 표시', [
          SwitchListTile(
            title: const Text('배경 표시'),
            value: !c.hideBackground,
            onChanged: (v) => c.state('hideBackground', !v),
          ),
        ]),
        control('ink', '필기 표시', [
          SwitchListTile(
            title: const Text('필기 표시'),
            value: !c.hideInk,
            onChanged: (v) => c.state('hideInk', !v),
          ),
        ]),
        command('fullscreen', '전체화면', () {
          _closeFilter();
          setState(() => immersive = true);
        }),
      ],
      'presentation' => [
        control('start', '발표 시작', [
          Wrap(
            children: [
              TextButton(
                onPressed: _startPresentation,
                child: const Text('현재 쪽부터'),
              ),
              TextButton(
                onPressed: () {
                  c.setPage(0);
                  _startPresentation();
                },
                child: const Text('처음부터'),
              ),
            ],
          ),
        ]),
        if (c.active?.supportsSlides == true)
          control('script', '발표 대본', [
            TextButton(
              onPressed: () => _showPanel('script'),
              child: const Text('발표 대본'),
            ),
          ]),
      ],
      _ => const [],
    };
  }

  Widget _lineOptions({bool indentOnly = false}) => Wrap(
    children: [
      for (final (mode, label)
          in indentOnly
              ? const [('indent', '들여쓰기'), ('outdent', '내어쓰기')]
              : const [
                  ('bullet', '글머리 기호'),
                  ('number', '번호'),
                  ('check', '체크리스트'),
                ])
        TextButton(
          onPressed: () =>
              _editTextContent((editor) => editor.toggleLinePrefix(mode)),
          child: Text(label),
        ),
    ],
  );

  List<_ToolControl> _shapeOptions() {
    final document = c.active;
    final page = c.page;
    final selected = document == null || page == null
        ? null
        : page.objects.where((object) {
            return object.kind == 'shape' &&
                c.selectionFor(document.id, page.id).contains(object.id);
          }).firstOrNull;
    final shape = selected?.shape ?? c.shape;
    final fillColor = selected == null
        ? c.settings['shapeFillColor'] as int? ?? c.color
        : selected.fillColor == null
        ? selected.color
        : selected.fillColor! | 0xff000000;
    final fill = selected == null
        ? c.settings['shapeFill'] as String? ?? 'none'
        : selected.fillColor == null
        ? 'none'
        : (selected.fillColor! >> 24) == 255
        ? 'filled'
        : 'light';
    void update(String key, Object value, void Function(PageObject) apply) {
      if (selected == null) {
        c.setting(key, value);
      } else {
        c.mutatePage((_) => apply(selected));
      }
    }

    int? fillValue(String mode, int color) => switch (mode) {
      'filled' => color,
      'light' => Color(color).withValues(alpha: .22).toARGB32(),
      _ => null,
    };
    _ToolControl control(String id, String label, List<Widget> children) => (
      id: id,
      label: label,
      action: null,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
    return [
      control('type', '종류', [
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final (value, label, icon) in _shapeTypes)
              FilterChip(
                avatar: Icon(icon, size: 14),
                label: Text(label),
                selected: shape == value,
                onSelected: (_) => update('shape', value, (object) {
                  if (object.shape == value) return;
                  object
                    ..shape = value
                    ..corners = []
                    ..vertices = const {'line', 'arrow'}.contains(value)
                        ? const [Offset.zero, Offset(1, 1)]
                        : [];
                }),
              ),
          ],
        ),
      ]),
      if (selected != null || !const {'line', 'arrow'}.contains(shape))
        control('size', '크기', [
          _slider(
            '크기',
            selected == null
                ? number(c.settings['shapeSize'], 56)
                : math.max(selected.width, selected.height),
            5,
            150,
            (value) => update('shapeSize', value, (object) {
              final ratio = value / math.max(object.width, object.height);
              final center = Offset(
                object.x + object.width / 2,
                object.y + object.height / 2,
              );
              object
                ..width *= ratio
                ..height *= ratio
                ..x = center.dx - object.width / 2
                ..y = center.dy - object.height / 2;
            }),
            unit: 'pt',
          ),
        ]),
      control('border', '테두리', [
        _slider(
          '선 굵기',
          selected?.lineWidth ?? c.width,
          1,
          8,
          (v) => update('width', v, (object) => object.lineWidth = v),
          unit: 'pt',
        ),
        _floatingSwatches(
          _inkColors,
          selected?.color ?? c.color,
          (v) => update('color', v, (object) => object.color = v),
        ),
        _segments(
          '선 모양',
          selected?.lineStyle ??
              c.settings['shapeStroke'] as String? ??
              'solid',
          const [('solid', '실선'), ('dash', '파선'), ('dot', '점선')],
          (v) => update('shapeStroke', v, (object) => object.lineStyle = v),
        ),
      ]),
      control('fill', '채우기', [
        _segments(
          '채움',
          fill,
          const [('none', '없음'), ('light', '연하게'), ('filled', '채움')],
          (v) => update(
            'shapeFill',
            v,
            (object) => object.fillColor = fillValue(v, fillColor),
          ),
        ),
        if (fill != 'none')
          _floatingSwatches(
            _inkColors,
            fillColor,
            (v) => update(
              'shapeFillColor',
              v,
              (object) => object.fillColor = fillValue(fill, v),
            ),
          ),
      ]),
      control('rotation', '회전', [
        _slider(
          '각도',
          (selected?.rotation ?? number(c.settings['shapeRotation'])) *
              180 /
              math.pi,
          -180,
          180,
          (v) {
            final radians = v * math.pi / 180;
            update(
              'shapeRotation',
              radians,
              (object) => object.rotation = radians,
            );
          },
          unit: '°',
        ),
      ]),
      if (!const {'line', 'arrow', 'circle', 'ellipse'}.contains(shape))
        control('rounding', '모서리', [
          _slider(
            '필렛',
            selected?.fillet ?? number(c.settings['shapeFillet']),
            0,
            75,
            (v) => update('shapeFillet', v, (object) => object.fillet = v),
            unit: 'pt',
          ),
        ]),
    ];
  }

  PageObject? get _selectedText {
    final doc = c.active;
    final page = c.page;
    if (doc == null || page == null) return null;
    final selected = c.selectionFor(doc.id, page.id);
    return page.objects
        .where(
          (object) =>
              object.kind == 'text' &&
              (selected.contains(object.id) || doc.isPlainText),
        )
        .firstOrNull;
  }

  Object? _textFormatValue(String key) {
    if (c.inlineText != null || _selectedText == null) return c.textValue(key);
    final object = _selectedText!;
    return switch (key) {
      'fontFamily' => object.fontFamily,
      'textSize' => object.fontSize,
      'textColor' => object.color,
      'textBold' => object.bold,
      'textItalic' => object.italic,
      'textUnderline' => object.underline,
      'textStrike' => object.strike,
      'textAlign' => object.align,
      'textLineHeight' => object.lineHeight,
      _ => c.textValue(key),
    };
  }

  void _setTextFormatting(String key, Object value) {
    final object = _selectedText;
    if (c.inlineText != null || object == null || object.body) {
      c.textSetting(key, value);
      return;
    }
    c.mutatePage((_) => applyObjectTextDefaults(object, {key: value}));
  }

  PageObject? get _selectedImage {
    final document = c.active;
    final page = c.page;
    if (document == null || page == null) return null;
    final selected = c.selectionFor(document.id, page.id);
    return page.objects
        .where(
          (object) =>
              object.kind == 'image' &&
              (selected.contains(object.id) || document.isImage),
        )
        .firstOrNull;
  }

  void _editTextContent(
    ValueChanged<DocumentTextController> change, {
    bool create = false,
  }) {
    if (c.locked) return;
    final document = c.active;
    final page = c.page;
    if (document == null || page == null) return;
    final activeEditor = c.inlineText;
    if (activeEditor != null) {
      change(activeEditor);
      c.changed(save: false);
      return;
    }

    final selected = c.selectionFor(document.id, page.id);
    final text = page.objects.where((object) => object.kind == 'text');
    final existing =
        text.where((object) => selected.contains(object.id)).firstOrNull ??
        text.where((object) => object.body).firstOrNull ??
        text.firstOrNull;
    if (existing == null && !create) {
      _closeFilter();
      if (openPanel == 'tools') _closePanel();
      _selectTool(InkTool.text);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('문서에서 편집할 글자를 먼저 선택하세요.')));
      return;
    }
    final object =
        existing ??
        PageObject(
          body: document.isPlainText,
          groupId: document.isPlainText ? newId() : null,
          annotation: true,
          x: page.margin,
          y: page.margin,
          width: math.max(50.0, page.width - page.margin * 2),
          height: document.isPlainText ? page.height - page.margin * 2 : 120,
        );
    final editor = DocumentTextController()..load(object);
    try {
      change(editor);
      c.mutatePage(
        (target) {
          if (object.body) {
            final segment = PageObject.fromJson(object.toJson())
              ..text = editor.text
              ..textRuns = List.of(editor.runs);
            if (existing == null) {
              reflowBody(document, target, segment);
            } else {
              reflowBody(document, target, updatedBody(document, segment));
            }
          } else {
            object
              ..text = editor.text
              ..textRuns = List.of(editor.runs);
            if (existing == null) target.objects.add(object);
          }
        },
        documentId: document.id,
        pageId: page.id,
      );
    } finally {
      editor.dispose();
    }
  }

  void _applyParagraphStyle(double size, bool bold) =>
      _editTextContent((editor) => editor.applyParagraphStyle(size, bold));

  Widget _tableControls() {
    final editor = c.inlineText;
    final text = editor?.text ?? '';
    final cursor = editor?.selection.extentOffset ?? -1;
    final table = cursor < 0 ? null : TextTableEditor.tableAt(text, cursor);
    return TextTableEditor(
      key: ValueKey((c.page?.id, c.editingTextObject?.id, table?.$1.start)),
      cells:
          table?.$2 ??
          [
            ['', ''],
            ['', ''],
          ],
      onApply: (value) {
        _editTextContent((editor) {
          final range = table?.$1;
          if (range != null && editor.text == text) {
            editor.selection = TextSelection(
              baseOffset: range.start,
              extentOffset: range.end,
            );
            editor.replaceSelection('$value\n');
          } else {
            editor.replaceSelection('\n$value\n');
          }
        }, create: true);
        _closeFilter();
      },
    );
  }

  Future<void> _insertLink() async {
    final document = c.activeId, page = c.page?.id;
    final input = TextEditingController();
    c.inlineFormatting = c.inlineText != null;
    try {
      final url = await panel<String>(
        context,
        '링크 삽입',
        (context) => Column(
          children: [
            TextField(
              controller: input,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: '링크 주소'),
              onSubmitted: (value) => Navigator.pop(context, value.trim()),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, input.text.trim()),
              child: const Text('삽입'),
            ),
          ],
        ),
      );
      if (!mounted ||
          c.activeId != document ||
          c.page?.id != page ||
          url == null ||
          url.isEmpty)
        return;
      _editTextContent((editor) => editor.replaceSelection(url), create: true);
    } finally {
      input.dispose();
      if (_filter == null) {
        c.inlineFormatting = false;
        c.focusInlineText?.call();
      }
    }
  }

  Widget _imageControls(String setting) {
    final object = _selectedImage;
    final document = c.active;
    final page = c.page;
    if (object == null || document == null || page == null) {
      return const Text('편집할 그림을 선택하세요.');
    }
    void rotate(int turns) {
      c.mutatePage(
        (target) {
          if (document.isImage) {
            target.quarterTurns = (target.quarterTurns + turns) % 4;
          } else {
            object.rotation += turns * math.pi / 2;
          }
        },
        documentId: document.id,
        pageId: page.id,
      );
    }

    return Wrap(
      spacing: 4,
      children: [
        if (setting == 'crop')
          TextButton(
            onPressed: () {
              _closeFilter();
              if (openPanel == 'tools') _closePanel();
              documentViews[document.id]?.currentState?.cropImage(
                page.id,
                object,
              );
            },
            child: const Text('자르기'),
          ),
        if (setting == 'rotate') ...[
          TextButton(onPressed: () => rotate(-1), child: const Text('왼쪽 90°')),
          TextButton(onPressed: () => rotate(1), child: const Text('오른쪽 90°')),
        ],
        if (setting == 'flip') ...[
          TextButton(
            onPressed: () => _flipImage(object, true),
            child: const Text('가로 뒤집기'),
          ),
          TextButton(
            onPressed: () => _flipImage(object, false),
            child: const Text('세로 뒤집기'),
          ),
        ],
        if (setting == 'size')
          for (final (label, scale) in const [('작게', .9), ('크게', 1.1)])
            TextButton(
              onPressed: () => c.mutatePage(
                (_) {
                  final ratio = math.min(
                    scale,
                    math.min(
                      (page.width - object.x) / object.width,
                      (page.height - object.y) / object.height,
                    ),
                  );
                  if (ratio <= 0 ||
                      object.width * ratio < 10 ||
                      object.height * ratio < 10)
                    return;
                  object.width *= ratio;
                  object.height *= ratio;
                },
                documentId: document.id,
                pageId: page.id,
              ),
              child: Text(label),
            ),
      ],
    );
  }

  Future<void> _flipImage(PageObject object, bool horizontal) async {
    final pdf = widget.pdf;
    final document = c.active, page = c.page;
    final asset = object.asset;
    if (pdf == null || document == null || page == null || asset == null)
      return;
    await run('그림 뒤집기', () async {
      final bytes = await pdf.asset(asset).readAsBytes();
      final result = await flipImageInBackground(bytes, horizontal: horizontal);
      final blob = await pdf.store.putBlob(result);
      if (!mounted ||
          c.active != document ||
          c.page != page ||
          c.locked ||
          !page.objects.contains(object) ||
          object.asset != asset)
        return;
      c.mutatePage(
        (_) => object.asset = blob,
        documentId: document.id,
        pageId: page.id,
      );
    });
  }

  Widget _transitionControls(String setting) {
    final page = c.page!;
    return Column(
      children: [
        if (setting == 'type')
          _segments(
            '화면 전환',
            page.transition,
            const [
              (PageTransition.none, '없음'),
              (PageTransition.fade, '밝기 변화'),
              (PageTransition.push, '밀어내기'),
              (PageTransition.wipe, '닦아내기'),
              (PageTransition.dissolve, '모자이크'),
            ],
            (value) => c.mutatePage((page) {
              page.transition = value;
              page.transitionEdited = true;
            }),
          ),
        if (setting == 'speed')
          _segments(
            '속도',
            page.transitionMilliseconds,
            const [(250, '빠르게'), (500, '보통'), (1000, '느리게')],
            (value) =>
                c.mutatePage((page) => page.transitionMilliseconds = value),
          ),
        if (setting == 'preview')
          TextButton(
            onPressed: () => _startPresentation(preview: true),
            child: const Text('미리보기'),
          ),
      ],
    );
  }

  Widget _effectControls(String setting) {
    final page = c.page!;
    final document = c.active!;
    final selection = c.selectionFor(document.id, page.id);
    final selected = page.objects
        .where((object) => selection.contains(object.id))
        .firstOrNull;
    String label(PageEffect effect) {
      final object = page.objects
          .where((object) => object.id == effect.objectId)
          .firstOrNull;
      final name = object == null || object.text.isEmpty
          ? '개체'
          : object.text.split('\n').first;
      final kind = switch (effect.kind) {
        EffectKind.appear => '나타나기',
        EffectKind.disappear => '사라지기',
        EffectKind.fade => '밝기 변화',
        EffectKind.move => '이동',
      };
      return '$name · $kind';
    }

    return Column(
      children: [
        if (setting == 'add' && selected == null)
          const Text('개체를 선택한 뒤 효과를 추가하세요.'),
        if (setting == 'add' && selected != null)
          Wrap(
            children: [
              for (final (kind, label) in const [
                (EffectKind.appear, '나타나기'),
                (EffectKind.disappear, '사라지기'),
              ])
                TextButton(
                  onPressed: () => c.mutatePage(
                    (page) => page.effects.add(
                      PageEffect(objectId: selected.id, kind: kind),
                    ),
                  ),
                  child: Text(label),
                ),
            ],
          ),
        if (setting == 'order' && page.effects.isEmpty)
          const Text('추가된 효과가 없어요.'),
        if (setting == 'order')
          for (final (index, effect) in page.effects.indexed)
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${index + 1}. ${label(effect)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  tooltip: '앞으로',
                  onPressed: index == 0
                      ? null
                      : () => c.mutatePage((page) {
                          page.effects.insert(
                            index - 1,
                            page.effects.removeAt(index),
                          );
                        }),
                  icon: const Icon(Icons.arrow_upward),
                ),
                IconButton(
                  tooltip: '효과 삭제',
                  onPressed: () =>
                      c.mutatePage((page) => page.effects.removeAt(index)),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
        if (setting == 'preview')
          TextButton(onPressed: _startPresentation, child: const Text('미리보기')),
      ],
    );
  }

  void _startPresentation({bool preview = false}) {
    final document = c.active;
    if (document == null) return;
    c.commitInlineText?.call();
    _closeFilter();
    setState(() {
      openPanel = null;
      pagesExpanded = false;
      _returnToTools = null;
    });
    c.state('laser', false);
    setState(() {
      _previewTransition = preview;
      presenting = true;
    });
  }

  static const _shapeTypes = [
    ('rectangle', '사각형', Icons.rectangle_outlined),
    ('circle', '원', Icons.circle_outlined),
    ('star', '별', Icons.star_outline),
    ('line', '직선', Icons.show_chart),
    ('arrow', '화살표', Icons.arrow_forward),
    ('square', '정사각형', Icons.crop_square),
    ('ellipse', '타원', Icons.panorama_fish_eye),
    ('triangle', '삼각형', Icons.change_history),
    ('polygon', '오각형', Icons.pentagon_outlined),
    ('hexagon', '육각형', Icons.hexagon_outlined),
  ];

  Widget _miniButton(
    String label,
    IconData? icon,
    double size,
    VoidCallback? onTap, {
    bool selected = false,
  }) => Padding(
    padding: const EdgeInsets.only(right: 4),
    child: SizedBox(
      width: size,
      height: size,
      child: Tooltip(
        message: label,
        child: MetalButton(
          label: label,
          selected: selected,
          onTap: onTap,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) Icon(icon, size: 18),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _panelContents(String name, Size viewport) {
    if (name == 'manage' || name == 'script') {
      final documentPages = name == 'manage' && c.inDocuments;
      final documentPanel = c.inDocuments;
      final maximum = math.min(
        viewport.height * .78,
        _layout.tablet ? 660.0 : 480.0,
      );
      final pages = c.active?.pages.length ?? 0;
      final compact = name == 'manage' && c.inDocuments && pages <= 3;
      return SizedBox(
        height: documentPanel
            ? null
            : compact
            ? math.min(maximum, 355.0)
            : maximum,
        child: BPanel(
          key: ValueKey((name, c.activeId)),
          controller: c,
          pdf: widget.pdf,
          showScript: name == 'script',
          expanded: pagesExpanded,
          onResize: name != 'manage' || !c.inDocuments
              ? null
              : () => setState(() => pagesExpanded = !pagesExpanded),
          onClose: _closePanel,
          onTools: documentPanel ? () => _showPanel('tools') : null,
          scroll: documentPages ? _pageScroll : null,
          onDragActive: documentPages
              ? (value) => _pageDragging.value = value
              : null,
          onImport: _insertPdf,
          onExtract: _extract,
          onNewPage: _newPage,
          onPageSettings: _pageSettings,
        ),
      );
    }
    if (name == 'paper' && _paperControls != null)
      return _details('용지 설정', _paperControls!);
    return _exportPanel();
  }

  static const _inkColors = [
    0xff29333d,
    0xffffffff,
    0xffb75e54,
    0xffc6a555,
    0xff6d91a9,
    0xff729581,
  ];
  static const _highlightColors = [
    0xffe7ca63,
    0xffedb27b,
    0xffdfa0b8,
    0xffa4c392,
    0xff95b7d5,
    0xffb7a0cb,
  ];
  static const _paperColors = [0xffffffff, 0xfff1e9d9, 0xffd7dbe2, 0xff292c2f];

  Widget _floatingSwatches(
    List<int> colors,
    int selected,
    ValueChanged<int> change,
  ) => _InlineSwatches(
    controller: c,
    colors: colors,
    selected: selected,
    onChanged: change,
  );

  Widget _swatches(List<int> colors, int selected, ValueChanged<int> change) =>
      SwatchRow(
        colors: colors,
        selected: selected,
        onChanged: change,
        onCustom: () async {
          final color = await colorPanel(context, c, initial: selected);
          if (mounted && color != null) change(color);
        },
      );

  Widget _segments<T>(
    String label,
    T selected,
    List<(T, String)> choices,
    ValueChanged<T> change,
  ) => OptionRow(
    label: label,
    choices: choices,
    isSelected: (value) => selected == value,
    onChanged: change,
  );

  Widget _details(String title, Widget body, {Widget? action}) =>
      SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          _layout.padding,
          0,
          _layout.padding,
          _layout.padding,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700, fontSize: 16),
                  ),
                ),
                ?action,
                IconButton(
                  tooltip: '닫기',
                  onPressed: _closePanel,
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
            body,
          ],
        ),
      );

  Size _paperSize(String paper, bool landscape) {
    final size = switch (paper) {
      'A5' => const Size(419.53, 595.28),
      '16:9' => const Size(960, 540),
      _ => const Size(595.28, 841.89),
    };
    return landscape == (size.width > size.height)
        ? size
        : Size(size.height, size.width);
  }

  Future<void> _newDocument() async {
    final input = TextEditingController();
    final title = await panel<String>(
      context,
      '새 파일',
      (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(
            Icons.description_outlined,
            size: 68,
            color: Theme.of(ctx).colorScheme.outline,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: input,
            decoration: const InputDecoration(
              labelText: '파일 이름',
              hintText: '제목 없는 노트',
            ),
            onSubmitted: (value) => Navigator.pop(ctx, value.trim()),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('취소'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, input.text.trim()),
                child: const Text('생성'),
              ),
            ],
          ),
        ],
      ),
      maxWidth: _layout.tablet ? 480 : 360,
    );
    Future<void>.delayed(const Duration(milliseconds: 400), input.dispose);
    if (!mounted || title == null) return;
    final paper = c.settings['defaultPaper'] as String? ?? 'A4';
    final size = _paperSize(
      paper,
      c.settings['defaultLandscape'] as bool? ?? (paper == '16:9'),
    );
    c.addDocument(
      title.isEmpty ? '제목 없는 노트' : title,
      pages: [
        NotePage(
          width: size.width,
          height: size.height,
          paperColor: c.settings['defaultPaperColor'] as int? ?? 0xffffffff,
        ),
      ],
    );
  }

  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> change, {
    required String unit,
    Color? opacityColor,
    bool showLabel = true,
  }) => Builder(
    builder: (anchorContext) => Row(
      children: [
        if (showLabel)
          SizedBox(
            width: 48,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
        Expanded(
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (opacityColor != null)
                Positioned(
                  left: 22,
                  right: 22,
                  height: 9,
                  child: CustomPaint(painter: _OpacityTrack(opacityColor)),
                ),
              SliderTheme(
                data: opacityColor == null
                    ? SliderTheme.of(context)
                    : SliderTheme.of(context).copyWith(
                        activeTrackColor: Colors.transparent,
                        inactiveTrackColor: Colors.transparent,
                      ),
                child: Slider(
                  value: value.clamp(min, max),
                  min: min,
                  max: max,
                  divisions: (max - min).round(),
                  onChanged: (value) => MetalConnections.activate(
                    anchorContext,
                    () => change(value),
                    target: 'preview',
                  ),
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          width: 58,
          child: TextFormField(
            key: ValueKey((label, value)),
            initialValue: value == value.roundToDouble()
                ? '${value.round()}'
                : value.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), ''),
            textAlign: TextAlign.end,
            style: const TextStyle(fontSize: 12),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              isDense: true,
              suffixText: unit,
              contentPadding: const EdgeInsets.all(5),
            ),
            onFieldSubmitted: (text) {
              final entered = double.tryParse(text.replaceAll(',', '.'));
              if (entered != null &&
                  entered.isFinite &&
                  entered >= min &&
                  entered <= max)
                change(entered);
            },
          ),
        ),
      ],
    ),
  );

  Future<void> _clearInk() async {
    final id = c.activeId;
    final page = c.page;
    if (page != null &&
        await confirmDelete(context, '현재 페이지의 필기를 모두 지울까요?') &&
        mounted) {
      c.mutatePage((p) => p.strokes.clear(), documentId: id, pageId: page.id);
    }
  }

  void _backup() => panel<void>(
    context,
    '백업 및 복원',
    (ctx) => Column(
      children: [
        ListTile(
          leading: const Icon(Icons.ios_share),
          title: const Text('백업 파일 내보내기'),
          onTap: () {
            Navigator.pop(ctx);
            setState(() {
              exportFormat = 'ALIGN';
              _exportBackup = true;
              openPanel = 'export';
            });
          },
        ),
        ListTile(
          leading: const Icon(Icons.file_open_outlined),
          title: const Text('백업 파일 불러오기'),
          onTap: () {
            Navigator.pop(ctx);
            _import();
          },
        ),
      ],
    ),
  );

  void _help() => panel<void>(
    context,
    '사용 안내',
    (ctx) => const Column(
      children: [
        ListTile(
          leading: Icon(Icons.folder_open_outlined),
          title: Text('문서 탭과 폴더 홈'),
          subtitle: Text(
            '상단 폴더 아이콘으로 돌아가고, 열린 문서는 탭을 눌러 이어서 봅니다. 문서 탭을 아래로 끌면 참고창이 열립니다.',
          ),
        ),
        ListTile(
          leading: Icon(Icons.edit_outlined),
          title: Text('필기 도구'),
          subtitle: Text('펜, 형광펜, 레이저, 지우개를 고른 다음 문서 방향에 나타나는 설정을 누릅니다.'),
        ),
        ListTile(
          leading: Icon(Icons.swipe_outlined),
          title: Text('세로 화면에서 도구 찾기'),
          subtitle: Text(
            '도구 줄을 옆으로 넘기면 더 많은 도구가 보입니다. 전체를 누르면 현재 문서의 모든 도구를 펼칩니다.',
          ),
        ),
      ],
    ),
  );

  void _settings() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          Widget heading(String label) => Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 5),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          );
          Widget row(String label, Widget value) => Column(
            children: [
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                title: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                  ),
                ),
                trailing: value,
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Divider(),
              ),
            ],
          );
          Widget toggle(
            String key,
            String label, {
            bool defaultValue = false,
          }) => row(
            label,
            SizedBox(
              width: 52,
              height: 44,
              child: Center(
                child: Transform.scale(
                  scale: .72,
                  child: Switch(
                    value: c.settings[key] as bool? ?? defaultValue,
                    onChanged: (value) {
                      c.setting(key, value);
                      update(() {});
                    },
                  ),
                ),
              ),
            ),
          );
          Widget option<T>(
            String key,
            String label,
            T current,
            List<(T, String)> values,
          ) => row(
            label,
            SizedBox(
              width: 116,
              child: DropdownButton<T>(
                isExpanded: true,
                alignment: Alignment.centerRight,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w400,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
                underline: const SizedBox.shrink(),
                value: current,
                items: [
                  for (final (value, name) in values)
                    DropdownMenuItem(value: value, child: Text(name)),
                ],
                onChanged: (value) {
                  if (value != null) {
                    c.setting(key, value);
                    update(() {});
                  }
                },
              ),
            ),
          );
          return Scaffold(
            appBar: AppBar(title: const Text('설정')),
            body: MetalLinkTarget(
              name: 'panel',
              child: SafeArea(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: ListView(
                      children: [
                        heading('화면과 조작'),
                        toggle('dark', '다크 모드'),
                        option('leftHand', '조작 방향', c.leftHand, const [
                          (false, '오른손'),
                          (true, '왼손'),
                        ]),
                        option(
                          'toolSize',
                          '도구 크기',
                          number(c.settings['toolSize'], 48),
                          const [(48.0, '기본'), (56.0, '크게'), (64.0, '더 크게')],
                        ),
                        toggle('portraitSideTools', '세로에서도 도구를 옆에 표시'),
                        toggle('night', '문서 야간 모드'),
                        heading('필기 환경'),
                        toggle('palmRejection', '손바닥 방지', defaultValue: true),
                        option(
                          'inkSmoothing',
                          '글씨 보정',
                          c.settings['inkSmoothing'] as int? ??
                              (c.settings['smooth'] == false ? 0 : 2),
                          const [(0, '없음'), (1, '약'), (2, '보통'), (3, '강')],
                        ),
                        option(
                          'inkInput',
                          '필기 입력',
                          c.settings['inkInput'] as String? ?? 'auto',
                          const [
                            ('auto', '자동'),
                            ('pen', '스타일러스'),
                            ('touch', '손가락'),
                          ],
                        ),
                        heading('문서 기본값'),
                        option(
                          'defaultPaper',
                          '기본 용지',
                          c.settings['defaultPaper'] as String? ?? 'A4',
                          const [('A4', 'A4'), ('A5', 'A5'), ('16:9', '16:9')],
                        ),
                        option(
                          'defaultLandscape',
                          '기본 용지 방향',
                          c.settings['defaultLandscape'] as bool? ??
                              (c.settings['defaultPaper'] == '16:9'),
                          const [(false, '세로'), (true, '가로')],
                        ),
                        option(
                          'defaultPaperColor',
                          '기본 용지 색상',
                          c.settings['defaultPaperColor'] as int? ?? 0xffffffff,
                          const [
                            (0xffffffff, '흰색'),
                            (0xfff1e9d9, '아이보리'),
                            (0xffd7dbe2, '회색'),
                            (0xff292c2f, '검정'),
                          ],
                        ),
                        ListTile(
                          dense: true,
                          title: const Text('기본 글꼴'),
                          trailing: Text(
                            const {
                                  'serif': '명조',
                                  'sans-serif': '고딕',
                                  'monospace': '고정 폭',
                                }[c.settings['fontFamily']] ??
                                c.settings['fontFamily'] as String? ??
                                '시스템',
                          ),
                          onTap: () async {
                            final value = await askText(
                              context,
                              '기본 글꼴',
                              value: c.settings['fontFamily'] as String? ?? '',
                              label: '설치된 글꼴 이름',
                            );
                            if (context.mounted && value != null) {
                              c.setting('fontFamily', value);
                              update(() {});
                            }
                          },
                        ),
                        option(
                          'exportDefault',
                          '내보내기 기본값',
                          c.settings['exportDefault'] as String? ?? 'pdf',
                          const [
                            ('pdf', 'PDF'),
                            ('pptx', 'PPTX'),
                            ('png', 'PNG'),
                            ('align', 'Align'),
                          ],
                        ),
                        heading('데이터 및 정보'),
                        ListTile(
                          dense: true,
                          title: const Text('백업 및 복원'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: _backup,
                        ),
                        ListTile(
                          dense: true,
                          title: const Text('사용 안내'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: _help,
                        ),
                        const SizedBox(height: 16),
                        const Center(child: Text('ALIGN NOTES · by 282Hz')),
                        const SizedBox(height: 24),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ),
  );

  Future<void> _newPage() async {
    _closePanel();
    var paper = '현재 페이지';
    var landscape = c.page!.displayWidth > c.page!.displayHeight;
    final current = Size(c.page!.displayWidth, c.page!.displayHeight);
    final choice = await panel<Size>(
      context,
      '새 페이지',
      (ctx) => StatefulBuilder(
        builder: (context, update) => Column(
          children: [
            DropdownButtonFormField<String>(
              initialValue: paper,
              decoration: const InputDecoration(labelText: '용지 크기'),
              items: [
                for (final name in ['현재 페이지', 'A4', 'A5', '16:9'])
                  DropdownMenuItem(value: name, child: Text(name)),
              ],
              onChanged: (value) => update(() {
                paper = value!;
                landscape = paper == '현재 페이지'
                    ? current.width > current.height
                    : paper == '16:9';
              }),
            ),
            SwitchListTile(
              title: const Text('가로 방향'),
              value: landscape,
              onChanged: (value) => update(() => landscape = value),
            ),
            FilledButton(
              onPressed: () {
                var size = switch (paper) {
                  'A4' => const Size(595.28, 841.89),
                  'A5' => const Size(419.53, 595.28),
                  '16:9' => const Size(960, 540),
                  _ => current,
                };
                if ((size.width > size.height) != landscape)
                  size = size.flipped;
                Navigator.pop(ctx, size);
              },
              child: const Text('삽입'),
            ),
          ],
        ),
      ),
    );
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
        await run('PDF 읽기', () async {
          all = await widget.pdf!.importPdf(file.bytes);
        });
        if (all == null || !mounted) continue;
        final selected = await _selectImportPages(all!);
        if (selected == null || selected.isEmpty || !mounted) continue;
        c.addDocument(file.name, pages: selected).metadata['originalFormat'] =
            'PDF';
      } else {
        await run('가져오기', () async {
          final doc = await service.import(file.name, file.bytes);
          if (mounted && doc?.metadata['importNotice'] is String) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(doc!.metadata['importNotice'])),
            );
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
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    if (result.isEmpty || !mounted) return;
    List<NotePage>? added;
    await run('PDF 읽기', () async {
      added = await pdf.importPdf(await result.first.readAsBytes());
    });
    if (!mounted ||
        added == null ||
        added!.isEmpty ||
        !identical(c.data.documents[doc.id], doc))
      return;
    final original = List<NotePage>.of(doc.pages);
    final insertion = original.indexWhere((p) => p.id == current) + 1;
    final ordered = List<NotePage>.of(original)
      ..insertAll(insertion > 0 ? insertion : original.length, added!);
    final inserted = added!.map((p) => p.id).toSet();
    final marked = <String>{};
    final choice = await panel<List<NotePage>>(
      context,
      'PDF 삽입 · 페이지 순서',
      (ctx) => StatefulBuilder(
        builder: (context, update) => Column(
          children: [
            SizedBox(
              height: math.min(360, MediaQuery.sizeOf(context).height * .52),
              child: ReorderableListView.builder(
                buildDefaultDragHandles: false,
                itemCount: ordered.length,
                onReorderItem: (from, to) => update(() {
                  final moved = ordered[from];
                  final ids = marked.contains(moved.id) ? marked : {moved.id};
                  final target = to > from ? to + 1 : to;
                  final before = ordered
                      .take(target)
                      .where((p) => ids.contains(p.id))
                      .length;
                  final pages = ordered
                      .where((p) => ids.contains(p.id))
                      .toList();
                  ordered.removeWhere((p) => ids.contains(p.id));
                  ordered.insertAll(
                    (target - before).clamp(0, ordered.length),
                    pages,
                  );
                }),
                itemBuilder: (context, index) {
                  final page = ordered[index];
                  return ReorderableDelayedDragStartListener(
                    key: ValueKey(page.id),
                    index: index,
                    child: ListTile(
                      leading: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Checkbox(
                            value: marked.contains(page.id),
                            onChanged: (value) => update(() {
                              if (value == true) {
                                marked.add(page.id);
                              } else {
                                marked.remove(page.id);
                              }
                            }),
                          ),
                          SizedBox(
                            width: 30,
                            height: 42,
                            child: RotatedBox(
                              quarterTurns: page.quarterTurns,
                              child: FutureBuilder(
                                future: pdf.render(page, width: 110),
                                builder: (context, snapshot) {
                                  final data = snapshot.data;
                                  return data == null
                                      ? ColoredBox(
                                          color: Color(page.paperColor),
                                          child: const Icon(
                                            Icons.description_outlined,
                                            size: 16,
                                            color: graphite,
                                          ),
                                        )
                                      : Image.memory(
                                          data,
                                          fit: BoxFit.contain,
                                          gaplessPlayback: true,
                                        );
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                      title: Text('${index + 1}쪽'),
                      subtitle: inserted.contains(page.id)
                          ? const Text('새로 삽입')
                          : null,
                      trailing: const Icon(Icons.drag_handle),
                    ),
                  );
                },
              ),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, ordered),
              child: const Text('삽입'),
            ),
          ],
        ),
      ),
    );
    if (mounted && choice != null) {
      final saved = c.replacePageOrder(doc.id, original, choice);
      if (saved && c.activeId == doc.id) setState(() => openPanel = 'manage');
      if (!saved)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('문서가 바뀌었습니다. PDF 삽입을 다시 시도해 주세요.')),
        );
    }
  }

  void _insertMemo() {
    if (c.locked) return;
    c.commitInlineText?.call();
    c.state('placingMemo', true);
    _selectTool(InkTool.hand);
  }

  Future<void> _insertEquation() async {
    final document = c.active;
    final page = c.page;
    final store = widget.pdf?.store;
    if (document == null || page == null || store == null || c.locked) return;
    final visible =
        documentViews[document.id]?.currentState?.visiblePageBounds(page) ??
        (Offset.zero & Size(page.width, page.height));
    final paper = Color(page.paperColor);
    final ink = paper.computeLuminance() < .3
        ? const Color(0xfff3f4f5)
        : const Color(0xff29333d);
    final result = await editEquation(
      context,
      paper: paper,
      ink: ink,
      leftHand: c.leftHand,
    );
    if (!mounted || result == null || c.locked) return;
    await run('수식 삽입', () async {
      final asset = await store.putBlob(result.png);
      if (!mounted ||
          c.locked ||
          !identical(c.data.documents[document.id], document) ||
          !document.pages.contains(page))
        return;
      final scale = math.min(
        1.0,
        math.min(
          visible.width * .9 / result.size.width,
          visible.height * .9 / result.size.height,
        ),
      );
      final rect = Rect.fromCenter(
        center: visible.center,
        width: result.size.width * scale,
        height: result.size.height * scale,
      );
      c.mutatePage(
        (p) => p.objects.add(
          PageObject(
            kind: 'equation',
            text: result.source,
            asset: asset,
            x: rect.left,
            y: rect.top,
            width: rect.width,
            height: rect.height,
            color: ink.toARGB32(),
            fontSize: equationFontSize * scale,
            annotation: true,
          ),
        ),
        documentId: document.id,
        pageId: page.id,
      );
      c.setTool(InkTool.lasso);
    });
  }

  Future<void> _insertFile() async {
    final service = transfer;
    final document = c.active;
    if (service == null || document == null || c.locked) return;
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'pptx', 'txt', 'png', 'jpg', 'jpeg'],
    );
    if (!mounted || files.isEmpty || c.active != document || c.locked) return;
    await run('파일 삽입', () async {
      final bytes = await files.first.readAsBytes();
      if (!mounted || c.active != document || c.locked) return;
      await service.import(
        files.first.name,
        bytes,
        insert: true,
        target: document,
      );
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
        bytes = await const MethodChannel('align_notes/camera')
            .invokeMethod<Uint8List>('capture');
      } else {
        final files = await FilePicker.pickFiles(
          type: gallery ? FileType.image : FileType.custom,
          allowedExtensions: gallery ? null : ['png', 'jpg', 'jpeg'],
        );
        bytes = files.isEmpty ? null : await files.first.readAsBytes();
      }
      if (!mounted || bytes == null || c.locked) return;
      final object = await service.imageObject(
        bytes,
        maxSize: Size(page.width * .75, page.height * .75),
      );
      if (!mounted ||
          c.locked ||
          !identical(c.data.documents[doc.id], doc) ||
          !doc.pages.contains(page))
        return;
      object.annotation = true;
      object.x = (page.width - object.width) / 2;
      object.y = (page.height - object.height) / 2;
      c.mutatePage(
        (page) => page.objects.add(object),
        documentId: doc.id,
        pageId: page.id,
      );
      c.setTool(InkTool.lasso);
    });
  }

  Future<List<NotePage>?> _selectImportPages(List<NotePage> pages) async {
    final selected = pages.map((p) => p.id).toSet();
    return panel<List<NotePage>>(
      context,
      'PDF 페이지',
      (ctx) => StatefulBuilder(
        builder: (context, set) => Column(
          children: [
            Row(
              children: [
                TextButton(
                  onPressed: () => set(() {
                    if (selected.length == pages.length)
                      selected.clear();
                    else
                      selected.addAll(pages.map((p) => p.id));
                  }),
                  child: const Text('전체 선택'),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: () => Navigator.pop(
                    ctx,
                    pages.where((p) => selected.contains(p.id)).toList(),
                  ),
                  child: Text('${selected.length}쪽 가져오기'),
                ),
              ],
            ),
            SizedBox(
              height: MediaQuery.sizeOf(context).height * .55,
              child: GridView.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 150,
                  childAspectRatio: .65,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                ),
                itemCount: pages.length,
                itemBuilder: (context, i) {
                  final p = pages[i];
                  return InkWell(
                    onTap: () => set(() {
                      if (!selected.add(p.id)) selected.remove(p.id);
                    }),
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: selected.contains(p.id)
                              ? photoYellow
                              : Colors.black12,
                          width: 2,
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        children: [
                          Expanded(
                            child: FutureBuilder(
                              future: widget.pdf!.render(p, width: 180),
                              builder: (context, snapshot) =>
                                  snapshot.data == null
                                  ? const SizedBox.shrink()
                                  : Image.memory(snapshot.data!),
                            ),
                          ),
                          Text('${i + 1}'),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _extract(List<NotePage> pages) {
    c.addDocument('${c.active!.title} · 추출', pages: pages);
  }

  void _export() {
    c.commitInlineText?.call();
    _closeFilter();
    setState(() {
      searching = false;
      final original = c.inDocuments ? c.active?.sourceExtension : null;
      exportFormat =
          original?.toUpperCase() ??
          (c.inDocuments
              ? switch (c.settings['exportDefault']) {
                  'pptx' => 'PPTX',
                  'png' => 'PNG',
                  'align' => 'ALIGN',
                  _ => 'PDF',
                }
              : 'ALIGN');
      includeBackground = true;
      includeInk = true;
      convertingFile = false;
      _exportBackup = false;
      openPanel = 'export';
    });
  }

  Widget _exportPanel() {
    final doc = c.inDocuments && !_exportBackup ? c.active : null;
    final original = doc?.sourceExtension?.toUpperCase();
    final formats = <(String, IconData)>[
      if (original != null && !convertingFile)
        (original, Icons.save_outlined)
      else ...[
        if (doc != null) ...const [
          ('PDF', Icons.picture_as_pdf_outlined),
          ('PPTX', Icons.slideshow_outlined),
          ('PNG', Icons.image_outlined),
          ('JPG', Icons.photo_outlined),
        ],
        if (doc?.supportsSlides == true) ('대본 TXT', Icons.notes),
        if (doc?.isPlainText == true) ('TXT', Icons.description_outlined),
        if (original == 'JPEG') ('JPEG', Icons.photo_outlined),
        ('ALIGN', Icons.inventory_2_outlined),
      ],
    ];
    final annotated =
        doc != null &&
        const {'PDF', 'PPTX', 'PNG', 'JPG', 'JPEG'}.contains(exportFormat);
    final image = const {'PNG', 'JPG', 'JPEG'}.contains(exportFormat);
    return _details(
      '공유 · 내보내기',
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('파일 형식', style: TextStyle(fontSize: 12)),
          if (original != null)
            TextButton(
              onPressed: () => setState(() {
                convertingFile = !convertingFile;
                if (!convertingFile) exportFormat = original;
              }),
              child: Text(convertingFile ? '원래 형식으로 저장' : '파일 변환'),
            ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final (format, icon) in formats)
                  _miniButton(
                    format,
                    icon,
                    54,
                    () => setState(() => exportFormat = format),
                    selected: format == exportFormat,
                  ),
              ],
            ),
          ),
          if (doc != null) ...[
            _exportOption(
              '필기 포함',
              includeInk,
              annotated ? (value) => setState(() => includeInk = value) : null,
            ),
            _exportOption(
              '배경 포함',
              includeBackground,
              annotated
                  ? (value) => setState(() => includeBackground = value)
                  : null,
            ),
          ],
          if (image)
            _segments('화질', exportWidth, const [
              (1800.0, '표준'),
              (3000.0, '고화질'),
            ], (value) => setState(() => exportWidth = value)),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              FilledButton.tonal(
                style: tonalActionStyle(context),
                onPressed: () => _sendExport(exportFormat),
                child: const Text('파일 저장'),
              ),
              const SizedBox(width: 7),
              FilledButton(
                onPressed: () => _sendExport(exportFormat, share: true),
                child: const Text('공유'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _exportOption(String label, bool value, ValueChanged<bool>? change) =>
      CheckboxListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: Text(label, style: const TextStyle(fontSize: 13)),
        value: change != null && value,
        onChanged: change == null ? null : (value) => change(value ?? false),
      );

  Future<void> _sendExport(String format, {bool share = false}) async {
    final service = transfer;
    final doc = c.inDocuments ? c.active : null;
    final grid = includeBackground && doc != null ? c.gridFor(doc.id) : null;
    if (service == null || format != 'ALIGN' && doc == null) return;
    _closePanel();
    Future<void> output(String name, Uint8List bytes, String mime) async {
      if (share) {
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile.fromData(bytes, mimeType: mime)],
            fileNameOverrides: [name],
            title: 'Align Notes',
          ),
        );
      } else {
        await service.saveAs(name, bytes);
      }
    }

    await run('$format 내보내기', () async {
      if (format == 'ALIGN') {
        await output(
          'Align Notes.align',
          await service.exportWorkspace(),
          'application/zip',
        );
        return;
      }
      final document = includeInk && includeBackground
          ? doc!
          : NoteDocument.fromJson(doc!.toJson());
      if (!includeInk) {
        for (final page in document.pages) {
          page.strokes.clear();
        }
      }
      if (!includeBackground) {
        for (final page in document.pages) {
          page.background = BackgroundKind.blank;
        }
      }
      final title = safeFilename(
        document.title.replaceFirst(RegExp(r'\.[a-zA-Z0-9]+$'), ''),
      );
      switch (format) {
        case 'PDF':
          await output(
            '$title.pdf',
            await service.exportPdf(
              document,
              grid: grid,
              presentationSteps: false,
            ),
            'application/pdf',
          );
        case '대본 TXT':
          await output(
            '$title-대본.txt',
            service.exportScript(document, presentationSteps: false),
            'text/plain',
          );
        case 'TXT':
          await output(
            '$title.txt',
            service.exportText(document),
            'text/plain',
          );
        case 'PPTX':
          await output(
            '$title.pptx',
            await service.exportPptx(document, grid: grid),
            'application/vnd.openxmlformats-officedocument.presentationml.presentation',
          );
        case 'PNG':
        case 'JPG':
        case 'JPEG':
          if (document.pages.length == 1) {
            final png = await service.renderPage(
              document.pages.first,
              grid: grid,
              maxWidth: exportWidth,
            );
            await output(
              '$title.${format.toLowerCase()}',
              format == 'PNG' ? png : await pngToJpegInBackground(png),
              format == 'PNG' ? 'image/png' : 'image/jpeg',
            );
          } else {
            await output(
              '$title-${format.toLowerCase()}.zip',
              await service.exportImages(
                document,
                jpeg: format != 'PNG',
                grid: grid,
                maxWidth: exportWidth,
              ),
              'application/zip',
            );
          }
      }
    });
  }

  Future<void> _search(String value) async {
    query = value;
    final generation = ++searchGeneration;
    if (value.trim().isEmpty) {
      setState(() => results = []);
      return;
    }
    final q = value.toLowerCase(),
        found =
            <({WorkspaceNode node, NotePage? page, String text, Rect? rect})>[];
    final scope = c.session['searchAll'] != false
        ? c.data.nodes
        : [
            ...c.children(c.folderId),
            if (c.folderId != null) ...c.descendants(c.folderId!),
          ];
    for (final n in scope.toSet()) {
      if (generation != searchGeneration) return;
      if (n.name.toLowerCase().contains(q) ||
          n.tags.any((t) => t.toLowerCase().contains(q)))
        found.add((node: n, page: null, text: n.name, rect: null));
      final doc = c.data.documents[n.documentId];
      if (doc == null) continue;
      for (final p in doc.pages) {
        if (generation != searchGeneration) return;
        final texts = <({String text, Rect? rect})>[
          (text: p.recognizedText, rect: null),
          if (p.bookmark != null) (text: p.bookmark!, rect: null),
          ...p.objects.map((o) => (text: o.text, rect: o.rect)),
        ];
        if (widget.pdf != null && p.source != null) {
          try {
            texts.addAll(
              (await widget.pdf!.text(p))
                  .map((t) => (text: t.text, rect: t.rect)),
            );
          } catch (_) {}
        }
        final match = texts
            .where((t) => t.text.toLowerCase().contains(q))
            .firstOrNull;
        if (match != null)
          found.add((node: n, page: p, text: match.text, rect: match.rect));
        if (found.length >= 200) break;
      }
      if (found.length >= 200) break;
    }
    if (mounted && generation == searchGeneration)
      setState(() => results = found);
  }

  Widget _searchResults() => Column(
    children: [
      Row(
        children: [
          TextButton(
            onPressed: () {
              c.state('searchAll', false);
              _search(query);
            },
            child: const Text('현재 폴더'),
          ),
          TextButton(
            onPressed: () {
              c.state('searchAll', true);
              _search(query);
            },
            child: const Text('전체'),
          ),
        ],
      ),
      Expanded(
        child: ListView.builder(
          itemCount: results.length,
          itemBuilder: (context, i) {
            final result = results[i];
            return ListTile(
              leading: Icon(
                result.node.isFolder
                    ? Icons.folder_outlined
                    : Icons.description_outlined,
              ),
              title: Text(result.node.name),
              subtitle: Text(
                result.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () {
                setState(() => searching = false);
                if (result.node.isFolder)
                  c.focusFolder(result.node.id);
                else {
                  c.openDocument(result.node.documentId!);
                  if (result.page != null) {
                    c.setPage(c.active!.pages.indexOf(result.page!));
                    if (result.rect != null)
                      c.state('focusHit', {
                        'nonce': DateTime.now().microsecondsSinceEpoch,
                        'doc': c.activeId,
                        'page': result.page!.id,
                        'rect': [
                          result.rect!.left,
                          result.rect!.top,
                          result.rect!.width,
                          result.rect!.height,
                        ],
                      });
                  }
                }
              },
            );
          },
        ),
      ),
    ],
  );
  void _pageSettings() {
    c.commitInlineText?.call();
    final doc = c.active;
    final current = c.page;
    if (doc == null || current == null) return;
    var background = current.background;
    var columns = current.columns;
    var columnGap = current.columnGap,
        margin = current.margin,
        backgroundSpacing = current.backgroundSpacing;
    var landscape = current.width > current.height;
    var rotatePaper = false;
    var fill = false;
    var paper = '유지';
    var color = current.paperColor;
    final controls = StatefulBuilder(
      builder: (context, update) {
        Future<void> apply(bool all) async {
          if (!await confirmDelete(
            context,
            all ? '이 문서의 모든 페이지에 용지 설정을 적용할까요?' : '현재 페이지에 용지 설정을 적용할까요?',
            title: '용지 설정 적용',
            action: '적용',
          ))
            return;
          if (!mounted ||
              c.locked ||
              c.active != doc ||
              !doc.pages.contains(current))
            return;
          c.checkpoint();
          for (final page in all ? doc.pages : [current]) {
            page.background = background;
            page.paperColor = color;
            page.layout = columns > 1 ? TextLayout.columns : TextLayout.body;
            page.columns = columns;
            page.columnGap = columnGap;
            page.margin = margin;
            page.backgroundSpacing = backgroundSpacing;
            final original = Size(page.width, page.height);
            final size = paper != '유지'
                ? _paperSize(paper, landscape)
                : !rotatePaper || landscape == (page.width > page.height)
                ? original
                : Size(page.height, page.width);
            if (size == original) continue;
            final sx = size.width / page.width, sy = size.height / page.height;
            final scale = fill ? math.max(sx, sy) : math.min(sx, sy);
            final dx = (size.width - page.width * scale) / 2,
                dy = (size.height - page.height * scale) / 2;
            for (final stroke in page.strokes) {
              stroke.width *= scale;
              stroke.points = stroke.points
                  .map(
                    (point) => InkPoint(
                      point.x * scale + dx,
                      point.y * scale + dy,
                      point.p,
                      point.t,
                      point.tilt,
                    ),
                  )
                  .toList();
            }
            for (final object in page.objects) {
              object.x = object.x * scale + dx;
              object.y = object.y * scale + dy;
              object.width *= scale;
              object.height *= scale;
              object.fontSize *= scale;
              if (object.fillet != null) object.fillet = object.fillet! * scale;
              object.corners = [
                for (final corner in object.corners) corner * scale,
              ];
            }
            page.sourceScale *= scale;
            page.sourceX = page.sourceX * scale + dx;
            page.sourceY = page.sourceY * scale + dy;
            page.width = size.width;
            page.height = size.height;
          }
          final flows = <String, ({NotePage page, PageObject object})>{};
          for (final p in doc.pages) {
            for (final o in p.objects.where(
              (o) => o.body && o.groupId != null,
            )) {
              flows.putIfAbsent(o.groupId!, () => (page: p, object: o));
            }
          }
          for (final flow in flows.values) {
            reflowBody(doc, flow.page, joinedBody(doc, flow.object));
          }
          c.changed();
          _closePanel();
        }

        final outline = Theme.of(context).colorScheme.outlineVariant;
        final original = Size(current.width, current.height);
        final size = paper == '유지'
            ? (landscape == (original.width > original.height)
                  ? original
                  : original.flipped)
            : _paperSize(paper, landscape);
        final previewScale = math.min(84 / size.width, 65 / size.height);
        final previewWidth = size.width * previewScale;
        final previewHeight = size.height * previewScale;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 82,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border.all(color: outline),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Container(
                width: previewWidth,
                height: previewHeight,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Color(color),
                  border: Border.all(color: outline),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Text(
                  paper == '유지' ? '원본' : paper,
                  style: TextStyle(
                    fontSize: 11,
                    color: Color(color).computeLuminance() < .35
                        ? Colors.white
                        : graphite,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            _segments(
              '크기',
              paper,
              const [
                ('유지', '원본'),
                ('A4', 'A4'),
                ('A5', 'A5'),
                ('16:9', '16:9'),
              ],
              (value) => update(() {
                paper = value;
                if (value == '16:9') landscape = true;
              }),
            ),
            _segments(
              '방향',
              landscape,
              const [(false, '세로'), (true, '가로')],
              (value) => update(() {
                landscape = value;
                rotatePaper = true;
              }),
            ),
            const Text('용지 색상', style: TextStyle(fontSize: 12)),
            _swatches(_paperColors, color, (value) {
              if (context.mounted) update(() => color = value);
            }),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              dense: true,
              title: const Text('용지 옵션'),
              children: [
                DropdownButtonFormField<BackgroundKind>(
                  initialValue: background,
                  decoration: const InputDecoration(labelText: '배경'),
                  items: [
                    for (final item in BackgroundKind.values)
                      DropdownMenuItem(
                        value: item,
                        child: Text(backgroundNames[item.index]),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) update(() => background = value);
                  },
                ),
                const SizedBox(height: 8),
                _segments('단', columns, const [
                  (1, '1단'),
                  (2, '2단'),
                  (3, '3단'),
                ], (value) => update(() => columns = value)),
                Row(
                  children: [
                    const SizedBox(
                      width: 60,
                      child: Text('사용자 지정', style: TextStyle(fontSize: 12)),
                    ),
                    DropdownButton<int>(
                      value: columns,
                      items: [
                        for (var i = 1; i <= 8; i++)
                          DropdownMenuItem(value: i, child: Text('$i단')),
                      ],
                      onChanged: (v) {
                        if (v != null) update(() => columns = v);
                      },
                    ),
                  ],
                ),
                _slider(
                  '단 간격',
                  columnGap,
                  0,
                  60,
                  (v) => update(() => columnGap = v),
                  unit: 'pt',
                ),
                _slider(
                  '여백',
                  margin,
                  8,
                  100,
                  (v) => update(() => margin = v),
                  unit: 'pt',
                ),
                _slider(
                  '배경 간격',
                  backgroundSpacing,
                  4,
                  60,
                  (v) => update(() => backgroundSpacing = v),
                  unit: 'pt',
                ),
                _segments('맞춤', fill, const [
                  (false, '비율 유지'),
                  (true, '채우기'),
                ], (value) => update(() => fill = value)),
              ],
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                FilledButton.tonal(
                  style: tonalActionStyle(context),
                  onPressed: () => apply(false),
                  child: const Text('이 페이지만'),
                ),
                const SizedBox(width: 7),
                FilledButton(
                  onPressed: () => apply(true),
                  child: const Text('문서 전체'),
                ),
              ],
            ),
          ],
        );
      },
    );
    setState(() {
      _paperReturnToExpandedPages = openPanel == 'manage'
          ? pagesExpanded
          : null;
      _paperControls = controls;
      openPanel = 'paper';
      pagesExpanded = false;
    });
  }

  void _recognizePage() {
    if (transfer == null || c.page == null) return;
    run('글자 인식', () async {
      final page = c.page!,
          bytes = await transfer!.renderPage(c.page!, maxWidth: 1600),
          hash = await widget.pdf!.store.putBlob(bytes);
      final lines = await OcrService().recognize(
        widget.pdf!.store.blobPath(hash),
      );
      page.recognizedText = lines.map((l) => l.text).join('\n');
      c.changed();
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('${lines.length}줄 인식')));
    });
  }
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
        if ((column + row).isOdd)
          canvas.drawRect(Rect.fromLTWH(column * 4.0, row * 4.0, 4, 4), gray);
      }
    }
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          colors: [color.withValues(alpha: 1), color.withValues(alpha: 0)],
        ).createShader(rect),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OpacityTrack oldDelegate) => oldDelegate.color != color;
}

class _InlineSwatches extends StatefulWidget {
  const _InlineSwatches({
    required this.controller,
    required this.colors,
    required this.selected,
    required this.onChanged,
  });
  final WorkspaceController controller;
  final List<int> colors;
  final int selected;
  final ValueChanged<int> onChanged;

  @override
  State<_InlineSwatches> createState() => _InlineSwatchesState();
}

class _InlineSwatchesState extends State<_InlineSwatches> {
  bool _custom = false;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      SwatchRow(
        colors: widget.colors,
        selected: widget.selected,
        onChanged: widget.onChanged,
        onCustom: () => setState(() => _custom = !_custom),
      ),
      if (_custom)
        ColorPalette(
          controller: widget.controller,
          initial: widget.selected,
          onApply: (color) {
            widget.onChanged(color);
            setState(() => _custom = false);
          },
        ),
    ],
  );
}

class _InkSample extends StatefulWidget {
  const _InkSample({
    required this.controller,
    required this.tool,
    required this.color,
    required this.width,
    required this.pressure,
    required this.opacity,
  });
  final WorkspaceController controller;
  final InkTool tool;
  final Color color;
  final double width, opacity;
  final int pressure;

  @override
  State<_InkSample> createState() => _InkSampleState();
}

class _InkSampleState extends State<_InkSample>
    with SingleTickerProviderStateMixin {
  late final animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _replay();
    });
  }

  void _replay() {
    if (MediaQuery.disableAnimationsOf(context)) {
      animation.value = 1;
    } else {
      animation.forward(from: 0);
    }
  }

  @override
  void didUpdateWidget(_InkSample old) {
    super.didUpdateWidget(old);
    if (old.tool != widget.tool ||
        old.color != widget.color ||
        old.width != widget.width ||
        old.pressure != widget.pressure ||
        old.opacity != widget.opacity)
      _replay();
  }

  @override
  void dispose() {
    animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 76,
    child: Stack(
      children: [
        Positioned.fill(
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, _) => LayoutBuilder(
              builder: (context, box) {
                final highlight =
                    widget.tool == InkTool.highlighter ||
                    widget.tool == InkTool.underline;
                final points = <InkPoint>[];
                for (var i = 0; i <= 120 * animation.value; i++) {
                  final t = i / 120;
                  points.add(
                    InkPoint(
                      20 + t * (box.maxWidth - 60),
                      highlight
                          ? box.maxHeight / 2
                          : 38 +
                                math.sin(t * math.pi * 6) *
                                    15 *
                                    math.sin(t * math.pi),
                      .25 + .7 * math.sin(t * math.pi).abs(),
                      i * 8,
                    ),
                  );
                }
                return CustomPaint(
                  painter: _StrokePreview(
                    [
                      InkStroke(
                        tool: widget.tool,
                        color: widget.color.toARGB32(),
                        width: widget.width,
                        pressure: widget.pressure,
                        opacity: widget.opacity,
                        points: points,
                      ),
                    ],
                    highlight
                        ? widget.color.withValues(alpha: widget.opacity)
                        : null,
                    const TextStyle(
                      fontSize: 16,
                      color: graphite,
                      fontFamily: 'sans-serif',
                      fontFamilyFallback: ['Malgun Gothic', 'Noto Sans CJK KR'],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        Positioned(
          right: 0,
          top: 0,
          child: IconButton(
            tooltip: '예시 다시 보기',
            onPressed: _replay,
            icon: const Icon(Icons.replay, size: 17, color: graphite),
          ),
        ),
      ],
    ),
  );
}

class _StrokePreview extends CustomPainter {
  final List<InkStroke> strokes;
  final Color? highlight;
  final TextStyle labelStyle;
  const _StrokePreview(this.strokes, this.highlight, this.labelStyle);

  @override
  void paint(Canvas canvas, Size size) {
    final paper = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(6),
    );
    canvas.clipRRect(paper);
    canvas.drawRRect(paper, Paint()..color = const Color(0xfff7f7f8));
    final tint = highlight;
    if (tint != null) {
      final text = TextPainter(
        text: TextSpan(text: '안녕하세요, 282Hz입니다', style: labelStyle),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: size.width);
      final origin = Offset(
        (size.width - text.width) / 2,
        (size.height - text.height) / 2,
      );

      for (final stroke in strokes) {
        InkPainter.drawStroke(canvas, stroke);
      }
      text.paint(canvas, origin);
      text.dispose();
    } else {
      for (final stroke in strokes) {
        InkPainter.drawStroke(canvas, stroke);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _StrokePreview old) => true;
}
