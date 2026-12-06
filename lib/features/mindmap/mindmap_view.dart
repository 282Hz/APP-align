import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../app/theme.dart';
import '../../models/workspace.dart';
import '../../services/workspace_controller.dart';
import '../../widgets/panels.dart';

const _folderEmojis = <(String, String)>[
  ('💡', '전구 아이디어'), ('📚', '책 공부'), ('📖', '책 독서'), ('📁', '폴더'),
  ('📂', '열린 폴더'), ('📝', '메모 노트'), ('✏️', '연필'), ('🖊️', '펜'),
  ('📌', '핀'), ('📎', '클립'), ('📐', '삼각자'), ('📏', '자'),
  ('🔬', '현미경 연구'), ('🧪', '시험관 화학 실험'), ('🧬', 'DNA 생물'),
  ('⚙️', '기어 설정'), ('📄', '문서'), ('📱', '스마트폰'), ('🔋', '배터리 전지'),
  ('📊', '차트'), ('📈', '그래프'), ('🧲', '자석'), ('🔧', '공구'),
  ('🧰', '공구 상자'), ('🔑', '열쇠'), ('🔍', '돋보기'), ('🌏', '지구'),
  ('🎒', '가방'), ('💻', '컴퓨터'), ('📷', '카메라'), ('💎', '보석'),
  ('🔗', '링크'), ('🏠', '집'), ('🗑️', '휴지통'), ('🧭', '나침반'),
  ('🎯', '과녁 목표'), ('🧮', '계산'), ('✂️', '가위'), ('💿', '디스크'),
  ('🗃️', '보관함'), ('🖼️', '그림'), ('📋', '클립보드'),
  ('😀', '웃음'), ('🍎', '사과'), ('🐻', '곰'), ('🚗', '자동차'),
  ('⚽', '축구'), ('⭐', '별'), ('❤️', '하트'), ('🏳️', '깃발'),
  ('🌿', '잎 식물'), ('🎨', '미술'), ('🎵', '음악'), ('🔖', '책갈피'),
];

Future<String?> _pickEmoji(BuildContext context, WorkspaceController c) async {
  var query = '';
  final recent = List<String>.from(c.settings['recentFolderEmojis'] as List? ?? const []);
  return panel<String>(context, '이모지 선택', (sheetContext) => StatefulBuilder(
    builder: (context, update) {
      final filter = query.trim().toLowerCase();
      final visible = _folderEmojis.where((item) =>
        item.$1.contains(filter) || item.$2.toLowerCase().contains(filter));
      Widget emoji(String value, String name) => IconButton(
        tooltip: name,
        onPressed: () => Navigator.pop(sheetContext, value),
        icon: Text(value, style: const TextStyle(fontSize: 21,
          fontFamily: 'Segoe UI Emoji', fontFamilyFallback: ['Noto Color Emoji', 'Apple Color Emoji'])),
        constraints: const BoxConstraints.tightFor(width: 39, height: 38),
        padding: EdgeInsets.zero,
      );
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          decoration: const InputDecoration(hintText: '이모지 검색', prefixIcon: Icon(Icons.search, size: 18)),
          onChanged: (value) => update(() => query = value),
        ),
        if (filter.isEmpty) ...[
          const SizedBox(height: 6),
          SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
            for (final value in {...recent, ..._folderEmojis.skip(42).take(8).map((item) => item.$1)})
              emoji(value, '이모지 $value'),
          ])),
          const Divider(height: 10),
          const Text('사용', style: TextStyle(fontSize: 12)),
        ],
        Wrap(children: [for (final item in visible) emoji(item.$1, item.$2)]),
        Align(alignment: Alignment.centerRight, child: FilledButton.tonal(
          style: tonalActionStyle(context),
          onPressed: () => Navigator.pop(sheetContext, ''), child: const Text('이모지 없음'),
        )),
      ]);
    },
  ), barrierColor: Colors.transparent);
}

Future<WorkspaceNode?> folderEditor(BuildContext context, WorkspaceController c, {
  WorkspaceNode? existing, String? suggested,
}) async {
  final name = TextEditingController(text: existing?.name ?? suggested ?? '');
  final tags = TextEditingController(text: existing?.tags.join(' ') ?? '');
  var selectedEmoji = existing?.emoji ?? '';
  final result = await panel<WorkspaceNode>(context, existing == null ? '새 폴더' : '폴더 수정',
    (sheetContext) => StatefulBuilder(builder: (context, update) {
      void save() {
        final title = name.text.trim().isEmpty ? '새 폴더' : name.text.trim();
        final parsed = tags.text.split(RegExp(r'[\s,#]+')).where((value) => value.isNotEmpty).toSet().toList();
        c.checkpointMap();
        final node = existing ?? c.addFolder(title, emoji: selectedEmoji, tags: parsed);
        if (existing != null) {
          node.emoji = selectedEmoji;
          node.tags = parsed;
          c.renameNode(node, title);
        }
        if (selectedEmoji.isNotEmpty) {
          final recent = List<String>.from(c.settings['recentFolderEmojis'] as List? ?? const [])
            ..remove(selectedEmoji);
          c.setting('recentFolderEmojis', [selectedEmoji, ...recent].take(8).toList());
        }
        Navigator.pop(sheetContext, node);
      }

      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Center(child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () async {
            final value = await _pickEmoji(context, c);
            if (context.mounted && value != null) update(() => selectedEmoji = value);
          },
          child: Tooltip(message: '이모지 선택', child: SizedBox(width: 94, height: 82,
            child: Stack(children: [
              Positioned.fill(child: CustomPaint(painter: NodePainter('', emoji: selectedEmoji))),
              const Positioned(right: 1, bottom: 7, child: CircleAvatar(
                radius: 11, backgroundColor: Colors.white, foregroundColor: graphite,
                child: Icon(Icons.edit_outlined, size: 14),
              )),
            ]),
          )),
        )),
        const SizedBox(height: 8),
        TextField(controller: name, decoration: InputDecoration(
          labelText: '폴더 이름', hintText: '새 폴더',
          suffixIcon: IconButton(tooltip: '폴더 태그', icon: const Icon(Icons.tag, size: 18), onPressed: () async {
            final value = await askText(context, '폴더 태그', label: '태그', value: tags.text);
            if (context.mounted && value != null) tags.text = value;
          }),
        ), onSubmitted: (_) => save()),
        const SizedBox(height: 10),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          FilledButton.tonal(style: tonalActionStyle(context), onPressed: () => Navigator.pop(sheetContext), child: const Text('취소')),
          const SizedBox(width: 7),
          FilledButton(onPressed: save, child: const Text('저장')),
        ]),
      ]);
    }),
  );
  Future<void>.delayed(const Duration(milliseconds: 400), () { name.dispose(); tags.dispose(); });
  return result;
}

class MindmapView extends StatefulWidget {
  final WorkspaceController controller;
  final bool sideTools;
  const MindmapView({super.key,required this.controller,this.sideTools = false});
  @override State<MindmapView> createState()=>_MindmapViewState();
}
class _MindmapViewState extends State<MindmapView> with SingleTickerProviderStateMixin {
  WorkspaceController get c=>widget.controller;
  final transform=TransformationController();
  late AnimationController camera;
  Animation<Matrix4>? tween;
  String? _focused;
  bool _initialized=false;
  Size viewport=Size.zero;
  final edgeAxes = <String, bool>{};

  Map<String, double> _iconSizes() {
    final nodes = {for (final node in c.data.nodes) node.id: node};
    final sizes = <String, double>{};
    for (final node in c.data.nodes) {
      if (sizes.containsKey(node.id)) continue;
      final chain = <WorkspaceNode>[];
      final visited = <String>{};
      WorkspaceNode? next = node;
      while (next != null && !sizes.containsKey(next.id) && visited.add(next.id)) {
        chain.add(next);
        next = nodes[next.parentId];
      }
      var size = next == null ? 100.0 : sizes[next.id] ?? 100.0;
      for (final item in chain.reversed) {
        size = math.max(49.0, size * .83);
        sizes[item.id] = size;
      }
    }
    return sizes;
  }
  @override void initState(){super.initState();camera=AnimationController(vsync:this,duration:motion)..addListener((){if(tween!=null){transform.value=tween!.value;if(mounted)setState((){});}});
    final saved=c.session['camera'] as List?;
    if(saved?.length==16){transform.value=Matrix4.fromList(saved!.map((e)=>(e as num).toDouble()).toList());_initialized=true;_focused=c.folderId;}
    camera.addStatusListener((status){if(status==AnimationStatus.completed)saveCamera();});
  }
  void focus(String? id) {
    c.focusFolder(id);_focused=id;
    final n=c.node(id);if(n==null){final roots=c.children(null);final center=roots.isEmpty?const Offset(500,450):Offset(roots.map((n)=>n.x).reduce((a,b)=>a+b)/roots.length,roots.map((n)=>n.y).reduce((a,b)=>a+b)/roots.length);transform.value=Matrix4.identity()..translateByDouble(viewport.width/2-center.dx,viewport.height/2-center.dy,0,1);saveCamera();return;}
    final children = [n, ...c.children(id)];
    final left = children.map((node) => node.x).reduce(math.min);
    final right = children.map((node) => node.x).reduce(math.max);
    final top = children.map((node) => node.y).reduce(math.min);
    final bottom = children.map((node) => node.y).reduce(math.max);
    final scale = math.min(
      (viewport.width - 24) / (right - left + 120),
      (viewport.height - 24) / (bottom - top + 140),
    ).clamp(.28, 1.2);
    final target = Matrix4.identity()
      ..translateByDouble(viewport.width / 2 - (left + right) / 2 * scale,
        viewport.height / 2 - (top + bottom) / 2 * scale, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
    tween=Matrix4Tween(begin:transform.value,end:target).animate(CurvedAnimation(parent:camera,curve:Curves.easeOutCubic));camera.forward(from:0);
  }
  void saveCamera(){c.session['camera']=transform.value.storage.toList();c.changed();}
  @override void dispose(){camera.dispose();transform.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>LayoutBuilder(builder:(context,box){
    viewport=box.biggest;
    if(!_initialized){_initialized=true;transform.value=Matrix4.identity()..translateByDouble(-330,-230,0,1);}
    if(c.folderId!=_focused){_focused=c.folderId;WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted)focus(c.folderId);});}
    final free=c.session['freeExplore']==true,selected=c.folderId;
    final visible=free?c.data.nodes:c.data.nodes.where((n)=>n.id==selected||n.parentId==selected).toList();
    final sizes = _iconSizes();
    final byId = {for (final node in visible) node.id: node};
    edgeAxes.removeWhere((id, _) => !sizes.containsKey(id));
    for (final node in visible) {
      final parent = byId[node.parentId];
      if (parent == null) continue;
      final delta = node.position - parent.position;
      final previous = edgeAxes[node.id];
      if (previous == null || (delta.dx.abs() - delta.dy.abs()).abs() > 5) {
        edgeAxes[node.id] = delta.dx.abs() >= delta.dy.abs();
      }
    }
    final a = transform.toScene(Offset.zero);
    final b = transform.toScene(Offset(viewport.width, viewport.height));
    final visibleRect = Rect.fromPoints(a, b).inflate(120);
    return Stack(children:[
      InteractiveViewer(transformationController:transform,boundaryMargin:const EdgeInsets.all(12000),constrained:false,
        minScale:.12,maxScale:4,interactionEndFrictionCoefficient:.00002,
        onInteractionUpdate:(_)=>setState((){}),onInteractionStart:(_){camera.stop();if(!free)c.state('freeExplore',true);},onInteractionEnd:(_)=>saveCamera(),
        child:SizedBox(width:12000,height:12000,child:Stack(clipBehavior:Clip.none,children:[
          Positioned.fill(child:CustomPaint(painter:ConnectionPainter(visible, selected, sizes, Map.of(edgeAxes)))),
          for (final node in visible.where((node) => visibleRect.contains(node.position)))
            Positioned(key: ValueKey(node.id), left: node.x - sizes[node.id]! / 2, top: node.y - sizes[node.id]! / 2,
              child: _MapNode(node: node, size: sizes[node.id]!, selected: node.id == selected,
                format: c.data.documents[node.documentId]?.metadata['originalFormat'] as String? ??
                  (node.name.contains('.') ? node.name.split('.').last.toUpperCase() : 'NOTE'),
                onTap: () { if (node.isFolder) { focus(node.id); } else { c.openDocument(node.documentId!); } },
                onSecondaryTap: (position) => _nodeMenu(node, position, extended: true),
                onStart: c.checkpointMap, onMove: (delta) => c.moveNode(node.id, delta),
                onEnd: (position, moved) async {
                  if (moved) await _drop(node, sizes);
                  if (mounted) await _nodeMenu(node, position);
                }),
            ),
        ]))),
      if(c.data.nodes.isEmpty)Center(child:Column(mainAxisSize:MainAxisSize.min,children:[
        FilledButton.icon(onPressed:()=>folderEditor(context,c),icon:const Icon(Icons.add),label:const Text('폴더 만들기')),
        const SizedBox(height:8),Text('by 282Hz',style:TextStyle(fontSize:10,color:Theme.of(context).colorScheme.onSurfaceVariant))])),
      Positioned(left:c.leftHand?(widget.sideTools?132:12):null,
        right:c.leftHand?null:(widget.sideTools?132:12),bottom:widget.sideTools?60:84,
        child:ToolButton(label:'전체 보기',size:44,icon:Icons.center_focus_weak,onTap:(){
        c.state('freeExplore',true);if(c.data.nodes.isEmpty)return;
        final minX=c.data.nodes.map((n)=>n.x-n.size).reduce(math.min),maxX=c.data.nodes.map((n)=>n.x+n.size).reduce(math.max);
        final minY=c.data.nodes.map((n)=>n.y-n.size).reduce(math.min),maxY=c.data.nodes.map((n)=>n.y+n.size).reduce(math.max);
        final scale=math.min((viewport.width-100)/(maxX-minX+80),(viewport.height-150)/(maxY-minY+80)).clamp(.12,1.3);
        transform.value=Matrix4.identity()..translateByDouble(viewport.width/2-(minX+maxX)/2*scale,viewport.height/2-(minY+maxY)/2*scale,0,1)..scaleByDouble(scale,scale,1,1);saveCamera();})),
    ]);
  });
  Future<void> _drop(WorkspaceNode node, Map<String, double> sizes) async {
    final target = c.data.nodes.where((other) => other.id != node.id &&
      (other.position - node.position).distance < (sizes[other.id] ?? 80) * .55).lastOrNull;
    if (target == null) return;
    if (target.isFolder && c.canReparent(node.id, target.id)) {
      c.reparent(node.id, target.id);
      c.moveNode(node.id, const Offset(155, 0));
    } else if (!target.isFolder && !node.isFolder) {
      final folder = await folderEditor(context, c, suggested: target.name);
      if (folder == null) return;
      folder.parentId = target.parentId;
      folder.x = target.x;
      folder.y = target.y;
      c.reparent(target.id, folder.id);
      c.reparent(node.id, folder.id);
      c.moveNode(target.id, const Offset(180, -65));
      c.moveNode(node.id, Offset(folder.x + 180 - node.x, folder.y + 65 - node.y));
    }
  }

  Future<void> _nodeMenu(WorkspaceNode node, Offset position, {bool extended = false}) async {
    final choice = await contextMenu<String>(context, position, [
      const PopupMenuItem(value: 'edit', child: Row(children: [
        Icon(Icons.edit_outlined, size: 17), SizedBox(width: 9), Text('수정'),
      ])),
      if (extended && node.isFolder) const PopupMenuItem(value: 'layout', child: Text('자동 배치')),
      if (extended) const PopupMenuItem(value: 'copy', child: Text('복제')),
      const PopupMenuItem(value: 'delete', child: Row(children: [
        Icon(Icons.delete_outline, size: 17, color: Color(0xffbc625c)),
        SizedBox(width: 9), Text('삭제', style: TextStyle(color: Color(0xffbc625c))),
      ])),
    ]);
    if (!mounted || choice == null || c.node(node.id) != node) return;
    switch (choice) {
      case 'edit':
        if (node.isFolder) {
          await folderEditor(context, c, existing: node);
        } else {
          final name = await askText(context, '이름 변경', value: node.name);
          if (mounted && name != null) { c.checkpointMap(); c.renameNode(node, name); }
        }
      case 'layout':
        c.autoLayout(node.id);
      case 'copy':
        c.checkpointMap();
        c.duplicateNode(node.id);
      case 'delete':
        var withChildren = true;
        if (node.isFolder && c.children(node.id).isNotEmpty) {
          final answer = await panel<bool>(context, '폴더 삭제', (context) => Column(children: [
            Text('${node.name} 폴더를 삭제할까요?'),
            Wrap(spacing: 8, children: [
              OutlinedButton(onPressed: () => Navigator.pop(context, false), child: const Text('폴더만 삭제')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('하위 포함 삭제')),
            ]),
          ]));
          if (answer == null || !mounted) return;
          withChildren = answer;
        } else if (!await confirmDelete(context, '${node.name} 항목을 삭제할까요?') || !mounted) {
          return;
        }
        c.checkpointMap();
        if (!withChildren) {
          for (final child in c.children(node.id)) { child.parentId = node.parentId; }
        }
        c.deleteNode(node.id);
    }
  }
}

class _MapNode extends StatefulWidget {
  final WorkspaceNode node;
  final bool selected;
  final String format;
  final double size;
  final VoidCallback onTap, onStart;
  final ValueChanged<Offset> onSecondaryTap;
  final ValueChanged<Offset> onMove;
  final void Function(Offset, bool) onEnd;

  const _MapNode({required this.node, required this.selected, required this.format, required this.size,
    required this.onTap, required this.onSecondaryTap, required this.onStart, required this.onMove, required this.onEnd});

  @override
  State<_MapNode> createState() => _MapNodeState();
}

class _MapNodeState extends State<_MapNode> {
  Offset? last;

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    return Semantics(label: node.name, button: true, child: GestureDetector(
      onTap: widget.onTap,
      onSecondaryTapUp: (event) => widget.onSecondaryTap(event.globalPosition),
      onLongPressMoveUpdate: (event) {
        final changed = event.localOffsetFromOrigin - (last ?? Offset.zero);
        if (changed.distanceSquared < 1) return;
        if (last == null) widget.onStart();
        last = event.localOffsetFromOrigin;
        widget.onMove(changed);
      },
      onLongPressStart: (_) => last = null,
      onLongPressEnd: (event) => widget.onEnd(event.globalPosition, last != null),
      child: SizedBox(width: widget.size, child: Column(children: [
        SizedBox.square(dimension: widget.size, child: CustomPaint(
          painter: NodePainter(node.isFolder ? '' : widget.format, emoji: node.emoji,
            selected: widget.selected, dark: Theme.of(context).brightness == Brightness.dark))),
        Text(node.name, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11, height: 1.2)),
      ])),
    ));
  }
}

class NodePainter extends CustomPainter {
  final String format, emoji;
  final bool selected, dark;
  NodePainter(this.format, {this.emoji = '', this.selected = false, this.dark = false});

  static Path outline(Size size, {required bool file}) {
    final w = size.width, h = size.height;
    if (file) {
      return Path()..moveTo(w * .19, h * .10)..lineTo(w * .64, h * .10)
        ..lineTo(w * .81, h * .28)..lineTo(w * .81, h * .90)
        ..lineTo(w * .19, h * .90)..close();
    }
    return Path()..moveTo(w * .06, h * .30)..quadraticBezierTo(w * .06, h * .23, w * .16, h * .23)
      ..lineTo(w * .43, h * .23)..lineTo(w * .55, h * .35)..lineTo(w * .86, h * .35)
      ..quadraticBezierTo(w * .94, h * .35, w * .94, h * .42)..lineTo(w * .94, h * .80)
      ..quadraticBezierTo(w * .94, h * .87, w * .84, h * .87)..lineTo(w * .16, h * .87)
      ..quadraticBezierTo(w * .06, h * .87, w * .06, h * .80)..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final file = format.isNotEmpty;
    final border = outline(size, file: file);
    canvas.drawPath(border, Paint()..color = file
      ? (dark ? const Color(0xff23262a) : Colors.white) : const Color(0xffb39960));
    if (file) {
      final ink = Paint()..color = (dark ? Colors.white : graphite).withValues(alpha: .24)..strokeWidth = 1;
      canvas.drawPath(Path()..moveTo(size.width * .64, size.height * .10)
        ..lineTo(size.width * .64, size.height * .28)..lineTo(size.width * .81, size.height * .28),
        ink..style = PaintingStyle.stroke);
      for (final fraction in [.38, .49, .60, .71, .82]) {
        final y = size.height * fraction;
        canvas.drawLine(Offset(size.width * .26, y), Offset(size.width * .74, y), ink);
      }
    }
    final label = file ? format : emoji;
    if (label.isNotEmpty) {
      final painter = TextPainter(
        text: TextSpan(text: label,
          style: TextStyle(
            color: file && dark ? Colors.white70 : graphite,
            fontFamily: file ? 'sans-serif' : 'Segoe UI Emoji',
            fontFamilyFallback: file ? null : const ['Noto Color Emoji', 'Apple Color Emoji'],
            fontSize: size.width * (file ? .20 : .42), fontWeight: FontWeight.w700,
          )),
        textDirection: TextDirection.ltr, maxLines: 1, ellipsis: '…',
      )..layout(maxWidth: size.width * .65);
      painter.paint(canvas, Offset((size.width - painter.width) / 2, size.height * (file ? .54 : .60) - painter.height / 2));
      painter.dispose();
    }
    if (selected || file) {
      canvas.drawPath(border, Paint()..color = selected ? const Color(0xffa48751) : const Color(0xffc4baaa)
        ..style = PaintingStyle.stroke..strokeWidth = selected ? 1.8 : 1);
    }
  }

  @override
  bool shouldRepaint(covariant NodePainter old) =>
      old.format != format || old.emoji != emoji || old.selected != selected || old.dark != dark;
}

class ConnectionPainter extends CustomPainter {
  ConnectionPainter(this.nodes, this.selected, this.sizes, this.axes)
      : signature = Object.hashAll(nodes.map((node) => Object.hash(node.id,
          node.parentId, node.x, node.y, sizes[node.id], axes[node.id])));

  final List<WorkspaceNode> nodes;
  final String? selected;
  final Map<String, double> sizes;
  final Map<String, bool> axes;
  final int signature;

  @override
  void paint(Canvas canvas, Size size) {
    final byId = {for (final node in nodes) node.id: node};
    for (final node in nodes) {
      final parent = byId[node.parentId];
      if (parent == null) continue;
      final horizontal = axes[node.id] ?? true;
      final delta = node.position - parent.position;
      final direction = (horizontal ? Offset(delta.dx.sign, 0) : Offset(0, delta.dy.sign));
      if (direction == Offset.zero) continue;
      final start = _edge(parent, sizes[parent.id]!, direction);
      final end = _edge(node, sizes[node.id]!, -direction);
      final span = ((end.dx - start.dx) * direction.dx + (end.dy - start.dy) * direction.dy);
      if (span <= 0) continue;
      final tail = math.min(28.0, span / 2);
      final middle = end - direction * tail;
      final turn = horizontal ? Offset(middle.dx, start.dy) : Offset(start.dx, middle.dy);
      final cross = middle - turn;
      final radius = math.min(6.0, math.min(tail, cross.distance / 2));
      final path = Path()..moveTo(start.dx, start.dy);
      if (radius > 0) {
        final vertical = cross / cross.distance;
        final a = turn - direction * radius, b = turn + vertical * radius;
        final c = middle - vertical * radius, d = middle + direction * radius;
        path..lineTo(a.dx, a.dy)..quadraticBezierTo(turn.dx, turn.dy, b.dx, b.dy)
          ..lineTo(c.dx, c.dy)..quadraticBezierTo(middle.dx, middle.dy, d.dx, d.dy);
      }
      path.lineTo(end.dx, end.dy);
      canvas.drawPath(path, Paint()..color = const Color(0xffa09685)
        .withValues(alpha: parent.id == selected || node.id == selected ? .95 : .68)
        ..style = PaintingStyle.stroke..strokeWidth = 1.35);
    }
  }

  Offset _edge(WorkspaceNode node, double size, Offset direction) {
    final center = Offset(size / 2, size / 2);
    final outline = NodePainter.outline(Size.square(size), file: !node.isFolder);
    var inside = 0.0, outside = size;
    for (var i = 0; i < 12; i++) {
      final mid = (inside + outside) / 2;
      if (outline.contains(center + direction * mid)) { inside = mid; } else { outside = mid; }
    }
    return node.position + direction * inside;
  }

  @override
  bool shouldRepaint(covariant ConnectionPainter old) => old.signature != signature || old.selected != selected;
}
