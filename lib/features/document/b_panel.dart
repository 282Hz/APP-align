import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import '../../models/workspace.dart';
import '../../services/pdf_service.dart';
import '../../services/workspace_controller.dart';
import '../../widgets/panels.dart';
import '../../widgets/document_tools.dart';
import '../mindmap/mindmap_view.dart';
import 'page_surface.dart';

class BPanel extends StatefulWidget {
  final WorkspaceController controller;
  final PdfService? pdf;
  final VoidCallback onImport;
  final VoidCallback onClose;
  final VoidCallback onNewPage, onPageSettings;
  final bool showScript, expanded;
  final VoidCallback? onResize, onTools;
  final ScrollController? scroll;
  final ValueChanged<bool>? onDragActive;
  final void Function(List<NotePage>) onExtract;
  const BPanel({
    super.key,
    required this.controller,
    required this.onImport,
    required this.onClose,
    required this.onNewPage,
    required this.onPageSettings,
    this.showScript = false,
    this.expanded = false,
    this.onResize,
    this.onTools,
    this.scroll,
    this.onDragActive,
    required this.onExtract,
    this.pdf,
  });
  @override
  State<BPanel> createState() => _BPanelState();
}

class _BPanelState extends State<BPanel> {
  WorkspaceController get c => widget.controller;
  final selected = <String>{};
  bool bookmarks = false;
  final _grid = GlobalKey();
  Timer? _autoScroll;
  Offset? _dragPosition;
  final _fallbackScroll = ScrollController();
  ScrollController get _scroll => widget.scroll ?? _fallbackScroll;

  void _dragStart() {
    widget.onDragActive?.call(true);
    HapticFeedback.selectionClick();
  }

  void _dragUpdate(DragUpdateDetails details) {
    _dragPosition = details.globalPosition;
    _autoScroll ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      final grid = _grid.currentContext?.findRenderObject();
      if (grid is! RenderBox || !_scroll.hasClients || _dragPosition == null)
        return;
      final y = grid.globalToLocal(_dragPosition!).dy;
      const edge = 42;
      final velocity = y < edge
          ? (y - edge).clamp(-42.0, 0.0)
          : (y - (grid.size.height - edge)).clamp(0.0, 42.0);
      final next = (_scroll.offset + velocity * .21).clamp(
        0.0,
        _scroll.position.maxScrollExtent,
      );
      if (next != _scroll.offset) _scroll.jumpTo(next);
    });
  }

  void _dragEnd() {
    _autoScroll?.cancel();
    _autoScroll = null;
    _dragPosition = null;
    widget.onDragActive?.call(false);
  }

  String? _browseFolder;
  bool get script => widget.showScript;
  String? scriptPage;
  TextEditingController? scriptInput;
  @override
  void dispose() {
    scriptInput?.dispose();
    _autoScroll?.cancel();
    _fallbackScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const level = 2;
    final isDoc = c.inDocuments;
    return Material(
      color: isDoc && !script
          ? context.toolStrip
          : Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    script
                        ? '대본'
                        : isDoc
                        ? '페이지 편집'
                        : '폴더',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
                if (!isDoc && _browseFolder != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Text(
                      '${c.node(_browseFolder)?.emoji ?? ''} ${c.node(_browseFolder)?.name ?? ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                if (widget.onTools != null)
                  IconButton(
                    tooltip: '전체 도구',
                    onPressed: widget.onTools,
                    icon: const Icon(Icons.tune, size: 18),
                  ),
                if (widget.onResize != null)
                  IconButton(
                    tooltip: widget.expanded ? '페이지 창 축소' : '페이지 창 확대',
                    onPressed: widget.onResize,
                    icon: Icon(
                      widget.expanded
                          ? Icons.close_fullscreen
                          : Icons.open_in_full,
                    ),
                  ),
                IconButton(
                  tooltip: '닫기',
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
          ),
          if (isDoc) ...[
            if (!script) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    for (final value in [false, true])
                      Expanded(
                        child: TextButton(
                          style: TextButton.styleFrom(
                            backgroundColor: bookmarks == value
                                ? alignGold.withValues(alpha: .22)
                                : null,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(6),
                            ),
                            minimumSize: const Size(0, 32),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => setState(() => bookmarks = value),
                          child: Text(
                            value ? '목차 · 책갈피' : '전체 페이지',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                child: Row(
                  children: [
                    _pageAction('삽입', Icons.add, c.locked ? null : _insertMenu),
                    _pageAction(
                      '복제',
                      Icons.copy_outlined,
                      c.locked ? null : () => c.duplicatePages(_ids),
                    ),
                    _pageAction(
                      '회전',
                      Icons.rotate_right,
                      c.locked
                          ? null
                          : () {
                              c.checkpoint();
                              for (final page in c.active!.pages.where(
                                (page) => _ids.contains(page.id),
                              )) {
                                page.quarterTurns = (page.quarterTurns + 1) % 4;
                              }
                              c.changed();
                            },
                    ),
                    _pageAction(
                      '책갈피',
                      Icons.bookmark_outline,
                      c.locked ? null : () => _pageMenu(c.page!),
                    ),
                    _pageAction('추출', Icons.content_cut, _extract),
                    _pageAction(
                      '삭제',
                      Icons.delete_outline,
                      c.locked ? null : _delete,
                    ),
                    _pageAction(
                      '용지',
                      Icons.description_outlined,
                      c.locked ? null : widget.onPageSettings,
                    ),
                  ],
                ),
              ),
            ],
            Expanded(child: script ? _script() : _pages(level)),
          ] else ...[
            if (level > 0)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: '전체 폴더',
                      onPressed: () => setState(() => _browseFolder = null),
                      icon: const Icon(Icons.home_outlined, size: 18),
                    ),
                    if (_browseFolder != null)
                      IconButton(
                        tooltip: '상위 폴더',
                        onPressed: () => setState(
                          () => _browseFolder = c.node(_browseFolder)?.parentId,
                        ),
                        icon: const Icon(Icons.arrow_upward, size: 18),
                      ),
                    Expanded(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        underline: const SizedBox.shrink(),
                        value: c.session['sort'] ?? 'name',
                        items: const [
                          DropdownMenuItem(value: 'free', child: Text('자유')),
                          DropdownMenuItem(value: 'name', child: Text('이름순')),
                          DropdownMenuItem(
                            value: 'created',
                            child: Text('생성순'),
                          ),
                          DropdownMenuItem(
                            value: 'modified',
                            child: Text('수정순'),
                          ),
                        ],
                        onChanged: (v) => c.state('sort', v),
                      ),
                    ),
                    IconButton(
                      tooltip: '정렬 방향',
                      onPressed: () => c.state(
                        'descending',
                        c.session['descending'] != true,
                      ),
                      icon: Icon(
                        c.session['descending'] == true
                            ? Icons.south
                            : Icons.north,
                        size: 16,
                      ),
                    ),
                  ],
                ),
              ),
            if (level > 0)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final mode in ['large', 'small', 'list'])
                    IconButton(
                      tooltip: mode == 'large'
                          ? '크게'
                          : mode == 'small'
                          ? '작게'
                          : '목록',
                      onPressed: () => c.state('folderView', mode),
                      icon: Icon(
                        mode == 'large'
                            ? Icons.grid_view
                            : mode == 'small'
                            ? Icons.apps
                            : Icons.view_list,
                        size: 20,
                      ),
                    ),
                ],
              ),
            Expanded(child: _nodes(level)),
          ],
        ],
      ),
    );
  }

  Widget _pageAction(String label, IconData icon, VoidCallback? onTap) =>
      Padding(
        padding: const EdgeInsets.only(right: 6),
        child: ToolFilter(label: label, icon: icon, onTap: onTap),
      );

  Future<void> _insertMenu() async {
    final action = await panel<String>(
      context,
      '페이지 삽입',
      (context) => Column(
        children: [
          ListTile(
            leading: const Icon(Icons.note_add_outlined),
            title: const Text('새 페이지'),
            onTap: () => Navigator.pop(context, 'page'),
          ),
          ListTile(
            leading: const Icon(Icons.picture_as_pdf_outlined),
            title: const Text('PDF 삽입 · 병합'),
            onTap: () => Navigator.pop(context, 'pdf'),
          ),
        ],
      ),
    );
    if (!mounted || c.locked) return;
    if (action == 'page') widget.onNewPage();
    if (action == 'pdf') widget.onImport();
    if (action == 'paper') widget.onPageSettings();
  }

  Set<String> get _ids => selected.isEmpty ? {c.page!.id} : Set.of(selected);
  Widget _script() {
    final page = c.page!;
    if (scriptPage != page.id) {
      scriptPage = page.id;
      scriptInput?.dispose();
      scriptInput = TextEditingController(text: page.script);
    }
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: '이전 페이지',
              onPressed: c.pageIndex() > 0
                  ? () => c.setPage(c.pageIndex() - 1)
                  : null,
              icon: const Icon(Icons.chevron_left),
            ),
            Text('${c.pageIndex() + 1} / ${c.active!.pages.length}'),
            IconButton(
              tooltip: '다음 페이지',
              onPressed: c.pageIndex() < c.active!.pages.length - 1
                  ? () => c.setPage(c.pageIndex() + 1)
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: TextField(
              controller: scriptInput,
              expands: true,
              maxLines: null,
              minLines: null,
              readOnly: c.locked,
              textAlignVertical: TextAlignVertical.top,
              decoration: const InputDecoration(
                hintText: '발표 대본',
                border: InputBorder.none,
              ),
              onChanged: (v) {
                page.script = v;
                c.changed();
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _pages(int level) {
    final doc = c.active!,
        pages = c.active!.pages
            .where((p) => !bookmarks || p.bookmark != null)
            .toList();
    selected.retainAll(doc.pages.map((page) => page.id).toSet());
    return LayoutBuilder(
      key: _grid,
      builder: (context, constraints) => GridView.builder(
        key: const ValueKey('page-thumbnails'),
        controller: _scroll,
        primary: false,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: constraints.maxWidth >= 660
              ? 4
              : constraints.maxWidth >= 312
              ? 3
              : 2,
          childAspectRatio: .70,
          crossAxisSpacing: 6,
          mainAxisSpacing: 6,
        ),
        padding: const EdgeInsets.all(8),
        itemCount: pages.length + (!bookmarks && !c.locked ? 1 : 0),
        itemBuilder: (context, i) {
          if (i == pages.length) {
            return DragTarget<List<String>>(
              onWillAcceptWithDetails: (_) => !c.locked,
              onAcceptWithDetails: (details) =>
                  c.reorderPages(details.data, doc.pages.length),
              builder: (context, candidates, rejected) => Container(
                height: 30,
                alignment: Alignment.topCenter,
                child: candidates.isEmpty
                    ? null
                    : const Divider(color: alignGold, thickness: 3),
              ),
            );
          }

          final p = pages[i],
              index = doc.pages.indexOf(p),
              current = index == c.pageIndex();
          final tile = GestureDetector(
            onTap: () {
              if (selected.isNotEmpty && level == 2) {
                setState(() {
                  if (!selected.add(p.id)) selected.remove(p.id);
                });
              } else {
                c.setPage(index);
              }
            },
            onLongPress: c.locked || bookmarks ? () => _pageMenu(p) : null,
            child: Container(
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: selected.contains(p.id)
                    ? photoYellow.withValues(alpha: .25)
                    : null,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: current
                      ? alignGold
                      : Theme.of(context).colorScheme.outlineVariant,
                  width: current ? 2 : 1,
                ),
              ),
              child: Column(
                children: [
                  Expanded(
                    child: Center(
                      child: AspectRatio(
                        aspectRatio: p.displayWidth / p.displayHeight,
                        child: IgnorePointer(
                          child: RotatedBox(
                            quarterTurns: p.quarterTurns,
                            child: PageSurface(
                              controller: c,
                              documentId: doc.id,
                              pageId: p.id,
                              pdf: widget.pdf,
                              thumbnail: true,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '${index + 1}',
                        style: const TextStyle(fontSize: 11),
                      ),
                      if (!bookmarks && !c.locked)
                        InkWell(
                          onTap: () => setState(() {
                            if (!selected.add(p.id)) selected.remove(p.id);
                          }),
                          child: Semantics(
                            label: '${index + 1}쪽 선택',
                            checked: selected.contains(p.id),
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Icon(
                                selected.contains(p.id)
                                    ? Icons.check_box
                                    : Icons.check_box_outline_blank,
                                size: 16,
                              ),
                            ),
                          ),
                        ),
                      if (p.bookmark != null)
                        const Icon(Icons.bookmark, size: 12),
                      if (!c.locked)
                        Flexible(
                          child: InkWell(
                            onTap: () => _pageMenu(p),
                            child: const Padding(
                              padding: EdgeInsets.all(4),
                              child: Icon(Icons.more_horiz, size: 16),
                            ),
                          ),
                        ),
                      if (c.locked && p.effects.isNotEmpty)
                        Flexible(
                          child: InkWell(
                            onTap: () => _effects(p),
                            child: Text(
                              ' ${List.generate(math.min(3, p.effects.length), (i) => ['①', '②', '③'][i]).join()}',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
          return DragTarget<List<String>>(
            onWillAcceptWithDetails: (_) => !c.locked,
            onAcceptWithDetails: (d) => c.reorderPages(d.data, index),
            builder: (context, candidates, rejected) => AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              padding: EdgeInsets.only(top: candidates.isEmpty ? 0 : 10),
              decoration: BoxDecoration(
                border: candidates.isEmpty
                    ? null
                    : const Border(
                        top: BorderSide(color: photoYellow, width: 4),
                      ),
              ),
              child: level == 2 && !c.locked && !bookmarks
                  ? LongPressDraggable<List<String>>(
                      data: selected.contains(p.id)
                          ? selected.toList()
                          : [p.id],
                      maxSimultaneousDrags: 1,
                      onDragStarted: _dragStart,
                      onDragUpdate: _dragUpdate,
                      onDragEnd: (_) => _dragEnd(),
                      feedback: Material(
                        elevation: 2,
                        child: SizedBox(
                          width:
                              (constraints.maxWidth -
                                  16 -
                                  (constraints.maxWidth >= 660
                                      ? 18
                                      : constraints.maxWidth >= 312
                                      ? 12
                                      : 6)) /
                              (constraints.maxWidth >= 660
                                  ? 4
                                  : constraints.maxWidth >= 312
                                  ? 3
                                  : 2),
                          child: AspectRatio(aspectRatio: .70, child: tile),
                        ),
                      ),
                      childWhenDragging: Opacity(opacity: .3, child: tile),
                      child: _dragPosition != null && selected.contains(p.id)
                          ? Opacity(opacity: .3, child: tile)
                          : tile,
                    )
                  : tile,
            ),
          );
        },
      ),
    );
  }

  Widget _nodes(int level) {
    final nodes = c.children(_browseFolder), sort = c.session['sort'] ?? 'name';
    if (sort == 'name')
      nodes.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
    if (sort == 'created') nodes.sort((a, b) => a.created.compareTo(b.created));
    if (sort == 'modified')
      nodes.sort((a, b) => a.modified.compareTo(b.modified));
    if (c.session['descending'] == true) {
      final reversed = nodes.reversed.toList();
      nodes
        ..clear()
        ..addAll(reversed);
    }
    void open(WorkspaceNode n) {
      if (n.isFolder)
        setState(() => _browseFolder = n.id);
      else {
        widget.onClose();
        c.openDocument(n.documentId!);
      }
    }

    if (nodes.isEmpty) return const Center(child: Text('비어 있는 폴더입니다'));
    Widget nodeIcon(WorkspaceNode node, double size) => SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: NodePainter(
          node.isFolder
              ? ''
              : (c.data.documents[node.documentId]?.metadata['originalFormat']
                        as String? ??
                    'NOTE'),
          folderColor: node.folderColorArgb,
          emoji: node.emoji,
          dark: c.dark,
        ),
      ),
    );

    if (sort == 'free' && level > 0 && nodes.isNotEmpty) {
      final minX = nodes.map((n) => n.x).reduce(math.min) - 70,
          minY = nodes.map((n) => n.y).reduce(math.min) - 50;
      return InteractiveViewer(
        constrained: false,
        minScale: .15,
        maxScale: 2,
        child: SizedBox(
          width: math.max(
            500,
            nodes.map((n) => n.x).reduce(math.max) - minX + 120,
          ),
          height: math.max(
            500,
            nodes.map((n) => n.y).reduce(math.max) - minY + 130,
          ),
          child: Stack(
            children: [
              for (final n in nodes)
                Positioned(
                  left: n.x - minX,
                  top: n.y - minY,
                  child: InkWell(
                    onTap: () => open(n),
                    child: SizedBox(
                      width: 90,
                      child: Column(
                        children: [
                          nodeIcon(n, 58),
                          Text(
                            n.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }
    final view = c.session['folderView'] ?? 'list';
    if (view == 'list' || level == 0)
      return ListView(
        children: [
          for (final n in nodes)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 10),
              leading: level > 0 ? nodeIcon(n, 46) : null,
              title: level == 0
                  ? Column(
                      children: [
                        nodeIcon(n, 44),
                        Text(
                          n.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 10),
                        ),
                      ],
                    )
                  : Text(n.name, maxLines: 2, overflow: TextOverflow.ellipsis),
              onTap: () => open(n),
            ),
        ],
      );
    return GridView.extent(
      maxCrossAxisExtent: view == 'large' ? 220 : 150,
      childAspectRatio: .92,
      children: [
        for (final n in nodes)
          InkWell(
            onTap: () => open(n),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                nodeIcon(n, view == 'large' ? 70 : 54),
                Text(
                  n.name,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _pageMenu(NotePage p) async {
    await panel<void>(
      context,
      '페이지 ${c.active!.pages.indexOf(p) + 1}',
      (ctx) => Column(
        children: [
          ListTile(
            leading: const Icon(Icons.checklist),
            title: const Text('선택'),
            onTap: () {
              setState(() => selected.add(p.id));
              c.state('bLevel', 2);
              Navigator.pop(ctx);
            },
          ),
          ListTile(
            leading: const Icon(Icons.copy),
            title: const Text('복제'),
            onTap: () {
              c.duplicatePages({p.id});
              Navigator.pop(ctx);
            },
          ),
          ListTile(
            leading: const Icon(Icons.rotate_right),
            title: const Text('회전'),
            onTap: () {
              c.mutatePage(
                (page) => page.quarterTurns = (page.quarterTurns + 1) % 4,
                pageId: p.id,
              );
              Navigator.pop(ctx);
            },
          ),
          ListTile(
            leading: const Icon(Icons.bookmark_outline),
            title: const Text('책갈피'),
            onTap: () async {
              Navigator.pop(ctx);
              final name = await askText(
                context,
                '책갈피',
                value: p.bookmark ?? '페이지 ${c.active!.pages.indexOf(p) + 1}',
              );
              if (name != null)
                c.mutatePage((page) => page.bookmark = name, pageId: p.id);
            },
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('삭제'),
            onTap: () async {
              Navigator.pop(ctx);
              if (await confirmDelete(context, '이 페이지를 삭제할까요?'))
                c.deletePages({p.id});
            },
          ),
        ],
      ),
    );
  }

  Future<void> _delete() async {
    if (c.locked) return;
    if (await confirmDelete(context, '선택한 ${_ids.length}개 페이지를 삭제할까요?')) {
      c.deletePages(_ids);
      setState(() => selected.clear());
    }
  }

  void _extract() {
    final pages = c.active!.pages
        .where((p) => _ids.contains(p.id))
        .map((p) => p.duplicate())
        .toList();
    widget.onExtract(pages);
  }

  void _effects(NotePage p) {
    panel<void>(
      context,
      '애니메이션 순서',
      (ctx) => SizedBox(
        height: math.min(360, p.effects.length * 64.0),
        child: StatefulBuilder(
          builder: (context, set) => ReorderableListView.builder(
            shrinkWrap: true,
            itemCount: p.effects.length,
            onReorder: (a, b) {
              if (c.locked) return;
              c.checkpoint();
              if (b > a) b--;
              final effect = p.effects.removeAt(a);
              p.effects.insert(b, effect);
              c.changed();
              set(() {});
            },
            itemBuilder: (context, i) => ListTile(
              key: ValueKey(p.effects[i].id),
              leading: Text('${i + 1}'),
              title: Text(
                ['나타나기', '사라지기', '페이드', '이동'][p.effects[i].kind.index],
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '자동 실행',
                    onPressed: () {
                      if (c.locked) return;
                      p.effects[i].automatic = !p.effects[i].automatic;
                      c.changed();
                      set(() {});
                    },
                    icon: Icon(
                      p.effects[i].automatic
                          ? Icons.play_circle
                          : Icons.touch_app,
                    ),
                  ),
                  IconButton(
                    tooltip: '효과 삭제',
                    onPressed: () {
                      if (c.locked) return;
                      c.checkpoint();
                      p.effects.removeAt(i);
                      c.changed();
                      set(() {});
                    },
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
