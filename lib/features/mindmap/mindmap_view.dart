import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../app/theme.dart';
import '../../models/workspace.dart';
import '../../services/workspace_controller.dart';
import '../../widgets/panels.dart';

Future<WorkspaceNode?> folderEditor(BuildContext context,WorkspaceController c,{WorkspaceNode? existing,String? suggested}) async {
  final name=TextEditingController(text:existing?.name??suggested??'');
  final tags=TextEditingController(text:existing?.tags.join(' ')??'');
  var shape=existing?.shape??NodeShape.folder,color=existing?.color??0xfff2d34f;
  final recent=c.data.nodes.expand((n)=>n.tags).toSet().toList();
  final result=await panel<WorkspaceNode>(context,existing==null?'폴더 만들기':'정보 수정',(ctx)=>StatefulBuilder(builder:(context,set)=>Column(
    crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Wrap(spacing:6,runSpacing:6,children:[for(final s in NodeShape.values)ToolButton(label:shapeNames[s.index],icon:shapeIcon(s),selected:shape==s,onTap:()=>set(()=>shape=s))]),
    const SizedBox(height:12),Align(alignment:Alignment.centerLeft,child:GestureDetector(onTap:()async{final v=await colorPanel(context,c,initial:color);if(v!=null)set(()=>color=v);},
      child:Container(width:48,height:48,decoration:BoxDecoration(color:Color(color),borderRadius:BorderRadius.circular(14),border:Border.all(color:Colors.black12))))),
    const SizedBox(height:12),TextField(controller:name,autofocus:true,decoration:const InputDecoration(labelText:'폴더 이름')),
    const SizedBox(height:12),TextField(controller:tags,decoration:const InputDecoration(labelText:'#태그'),onChanged:(_)=>set((){})),
    Wrap(spacing:6,children:[for(final tag in recent.where((t)=>!tags.text.split(' ').contains(t)&&t.toLowerCase().contains(tags.text.split(' ').last.replaceAll('#','').toLowerCase())).take(8))
      ActionChip(label:Text('#$tag'),onPressed:()=>set(()=>tags.text='${tags.text} $tag'.trim()))]),
    const SizedBox(height:16),Align(alignment:Alignment.centerRight,child:FilledButton(onPressed:(){
      if(name.text.trim().isEmpty)return;
      final parsed=tags.text.split(RegExp(r'[\s,#]+')).where((v)=>v.isNotEmpty).toSet().toList();
      final n=existing??c.addFolder(name.text.trim(),shape:shape,color:color,tags:parsed);
      if(existing!=null){c.renameNode(n,name.text.trim());n.shape=shape;n.color=color;n.tags=parsed;c.changed();}
      Navigator.pop(ctx,n);
    },child:const Text('저장')))])));
  Future<void>.delayed(const Duration(milliseconds:400),(){name.dispose();tags.dispose();});return result;
}
IconData shapeIcon(NodeShape s)=>switch(s){
  NodeShape.folder=>Icons.folder_outlined,NodeShape.rectangle=>Icons.crop_square,NodeShape.circle=>Icons.circle_outlined,
  NodeShape.triangle=>Icons.change_history,NodeShape.star=>Icons.star_outline,NodeShape.polygon=>Icons.pentagon_outlined,
  NodeShape.hexagon=>Icons.hexagon_outlined,NodeShape.donut=>Icons.donut_large};

class MindmapView extends StatefulWidget {
  final WorkspaceController controller;
  const MindmapView({super.key,required this.controller});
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
  @override void initState(){super.initState();camera=AnimationController(vsync:this,duration:motion)..addListener((){if(tween!=null){transform.value=tween!.value;if(mounted)setState((){});}});
    final saved=c.session['camera'] as List?;
    if(saved?.length==16){transform.value=Matrix4.fromList(saved!.map((e)=>(e as num).toDouble()).toList());_initialized=true;_focused=c.folderId;}
    camera.addStatusListener((status){if(status==AnimationStatus.completed)saveCamera();});
  }
  void focus(String? id) {
    c.focusFolder(id);_focused=id;
    final n=c.node(id);if(n==null){final roots=c.children(null);final center=roots.isEmpty?const Offset(500,450):Offset(roots.map((n)=>n.x).reduce((a,b)=>a+b)/roots.length,roots.map((n)=>n.y).reduce((a,b)=>a+b)/roots.length);transform.value=Matrix4.identity()..translateByDouble(viewport.width/2-center.dx,viewport.height/2-center.dy,0,1);saveCamera();return;}
    final scale=transform.value.getMaxScaleOnAxis().clamp(.5,1.6);
    final target=Matrix4.identity()..translateByDouble(145-n.x*scale,viewport.height*.45-n.y*scale,0,1)..scaleByDouble(scale,scale,1,1);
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
    return Stack(children:[
      InteractiveViewer(transformationController:transform,boundaryMargin:const EdgeInsets.all(12000),constrained:false,
        minScale:.12,maxScale:4,interactionEndFrictionCoefficient:.00002,
        onInteractionUpdate:(_)=>setState((){}),onInteractionStart:(_){camera.stop();if(!free)c.state('freeExplore',true);},onInteractionEnd:(_)=>saveCamera(),
        child:SizedBox(width:12000,height:12000,child:Stack(clipBehavior:Clip.none,children:[
          Positioned.fill(child:CustomPaint(painter:ConnectionPainter(visible,selected))),
          for(final n in visible.where((n){final rect=Rect.fromCenter(center:n.position,width:n.size+200,height:n.size+250);final a=transform.toScene(Offset.zero),b=transform.toScene(Offset(viewport.width,viewport.height));return rect.overlaps(Rect.fromPoints(a,b).inflate(180));}))Positioned(key:ValueKey(n.id),left:n.x-n.size/2,top:n.y-n.size/2,
            child:_MapNode(node:n,selected:n.id==selected,scale:()=>transform.value.getMaxScaleOnAxis(),
              onTap:(){if(n.isFolder){focus(n.id);}else{c.openDocument(n.documentId!);}},
              onStart:()=>c.checkpointMap(),onMove:(delta)=>c.moveNode(n.id,delta),
              onEnd:(moved)=>moved?_drop(n):_nodeMenu(n)))
        ]))),
      if(c.data.nodes.isEmpty)Center(child:Column(mainAxisSize:MainAxisSize.min,children:[
        FilledButton.icon(onPressed:()=>folderEditor(context,c),icon:const Icon(Icons.add),label:const Text('폴더 만들기')),
        const SizedBox(height:8),Text('by 282Hz',style:TextStyle(fontSize:10,color:Theme.of(context).colorScheme.onSurfaceVariant))])),
      Positioned(right:16,top:12,child:Text(free?'자유 탐색':'',style:Theme.of(context).textTheme.labelSmall)),
      Positioned(right:16,bottom:110,child:ToolButton(label:'전체 보기',icon:Icons.center_focus_weak,onTap:(){
        c.state('freeExplore',true);if(c.data.nodes.isEmpty)return;
        final minX=c.data.nodes.map((n)=>n.x-n.size).reduce(math.min),maxX=c.data.nodes.map((n)=>n.x+n.size).reduce(math.max);
        final minY=c.data.nodes.map((n)=>n.y-n.size).reduce(math.min),maxY=c.data.nodes.map((n)=>n.y+n.size).reduce(math.max);
        final scale=math.min((viewport.width-100)/(maxX-minX+80),(viewport.height-150)/(maxY-minY+80)).clamp(.12,1.3);
        transform.value=Matrix4.identity()..translateByDouble(viewport.width/2-(minX+maxX)/2*scale,viewport.height/2-(minY+maxY)/2*scale,0,1)..scaleByDouble(scale,scale,1,1);saveCamera();})),
    ]);
  });
  Future<void> _drop(WorkspaceNode n) async {
    final target=c.data.nodes.where((other)=>other.id!=n.id&&(other.position-n.position).distance<other.size*.65).lastOrNull;
    if(target==null)return;
    if(target.isFolder){if(c.canReparent(n.id,target.id)){c.reparent(n.id,target.id);c.moveNode(n.id,const Offset(180,0));}}
    else if(!n.isFolder){final folder=await folderEditor(context,c,suggested:target.name);if(folder!=null){
      folder.parentId=target.parentId;folder.x=target.x;folder.y=target.y;c.reparent(target.id,folder.id);c.reparent(n.id,folder.id);
      c.moveNode(target.id,const Offset(200,-65));c.moveNode(n.id,Offset(folder.x+200-n.x,folder.y+65-n.y));c.changed();}}
  }
  Future<void> _nodeMenu(WorkspaceNode n) async {
    await panel<void>(context,n.name,(ctx)=>Column(children:[
      ListTile(leading:const Icon(Icons.edit_outlined),title:const Text('정보 수정'),onTap:()async{
        Navigator.pop(ctx);if(n.isFolder){await folderEditor(context,c,existing:n);}else{final name=await askText(context,'이름 변경',value:n.name);if(name!=null)c.renameNode(n,name);}}),
      ListTile(leading:const Icon(Icons.transform),title:const Text('크기 · 회전'),onTap:(){Navigator.pop(ctx);_transform(n);}),
      if(n.isFolder)ListTile(leading:const Icon(Icons.auto_awesome_mosaic_outlined),title:const Text('자동 배치'),onTap:(){c.autoLayout(n.id);Navigator.pop(ctx);}),
      ListTile(leading:const Icon(Icons.copy),title:const Text('복제'),onTap:(){c.duplicateNode(n.id);Navigator.pop(ctx);}),
      ListTile(leading:const Icon(Icons.delete_outline),title:const Text('삭제'),onTap:()async{Navigator.pop(ctx);if(await confirmDelete(context,'${n.name}${n.isFolder?' 및 모든 하위 항목을':'을'} 삭제할까요?'))c.deleteNode(n.id);})]));
  }
  void _transform(WorkspaceNode n) {
    double size=n.size,rotation=n.rotation;
    panel<void>(context,'크기 · 회전',(ctx)=>StatefulBuilder(builder:(context,set)=>Column(children:[
      Slider(value:size,min:40,max:180,label:size.round().toString(),onChanged:(v)=>set(()=>size=v)),
      Slider(value:rotation,min:-math.pi,max:math.pi,label:'${(rotation*180/math.pi).round()}°',onChanged:(v)=>set(()=>rotation=v)),
      FilledButton(onPressed:(){n.size=size;n.rotation=rotation;c.changed();Navigator.pop(ctx);},child:const Text('적용'))])));
  }
}

class _MapNode extends StatefulWidget {
  final WorkspaceNode node;
  final bool selected;
  final double Function() scale;
  final VoidCallback onTap,onStart;
  final void Function(Offset) onMove;
  final void Function(bool) onEnd;
  const _MapNode({required this.node,required this.selected,required this.scale,required this.onTap,required this.onStart,required this.onMove,required this.onEnd});
  @override State<_MapNode> createState()=>_MapNodeState();
}
class _MapNodeState extends State<_MapNode> {
  Offset last=Offset.zero;double moved=0;
  @override Widget build(BuildContext context) {
    final n=widget.node;
    return Semantics(label:n.name,button:true,child:GestureDetector(onTap:widget.onTap,
      onLongPressStart:(_){last=Offset.zero;moved=0;widget.onStart();},
      onLongPressMoveUpdate:(d){final delta=(d.offsetFromOrigin-last)/widget.scale();last=d.offsetFromOrigin;moved+=delta.distance;widget.onMove(delta);},
      onLongPressEnd:(_)=>widget.onEnd(moved>8),child:SizedBox(width:n.size,height:n.size+52,child:Column(children:[
        Container(width:n.size,height:n.size,decoration:BoxDecoration(border:widget.selected?Border.all(color:photoYellow,width:1.5):null,borderRadius:BorderRadius.circular(12)),
          child:Transform.rotate(angle:n.rotation,child:CustomPaint(painter:NodePainter(n.shape,Color(n.color),file:!n.isFolder)))),
        const SizedBox(height:6),SizedBox(width:n.size+20,child:Text(n.name,textAlign:TextAlign.center,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:12,height:1.3)))
      ]))));
  }
}
class NodePainter extends CustomPainter {
  final NodeShape shape;final Color color;final bool file;
  NodePainter(this.shape,this.color,{this.file=false});
  @override void paint(Canvas canvas,Size size) {
    final r=Offset.zero&size,p=Paint()..color=color,center=r.center;
    if(file){canvas.drawRRect(RRect.fromRectAndRadius(r.deflate(10),const Radius.circular(8)),p);
      final ink=Paint()..color=graphite.withValues(alpha:.4)..strokeWidth=2;
      for(var i=0;i<3;i++)canvas.drawLine(Offset(22,30+i*9.0),Offset(size.width-22,30+i*9.0),ink);return;}
    switch(shape){
      case NodeShape.folder:
        final path=Path()..moveTo(5,20)..quadraticBezierTo(5,12,13,12)..lineTo(size.width*.43,12)..lineTo(size.width*.55,23)..lineTo(size.width-10,23)..quadraticBezierTo(size.width-5,23,size.width-5,30)..lineTo(size.width-5,size.height-14)..quadraticBezierTo(size.width-5,size.height-7,size.width-13,size.height-7)..lineTo(13,size.height-7)..quadraticBezierTo(5,size.height-7,5,size.height-14)..close();canvas.drawPath(path,p);
      case NodeShape.rectangle:canvas.drawRRect(RRect.fromRectAndRadius(r.deflate(7),const Radius.circular(10)),p);
      case NodeShape.circle:canvas.drawCircle(center,size.width*.42,p);
      case NodeShape.donut:canvas.drawCircle(center,size.width*.31,p..style=PaintingStyle.stroke..strokeWidth=size.width*.22);
      default:
        final count=switch(shape){NodeShape.triangle=>3,NodeShape.star=>10,NodeShape.hexagon=>6,_=>5};
        final path=Path();for(var i=0;i<count;i++){final radius=size.width*(shape==NodeShape.star&&i.isOdd? .22:.44),a=-math.pi/2+i*math.pi*2/count;
          final point=center+Offset(math.cos(a)*radius,math.sin(a)*radius);if(i==0)path.moveTo(point.dx,point.dy);else path.lineTo(point.dx,point.dy);}path.close();canvas.drawPath(path,p);
    }
  }
  @override bool shouldRepaint(covariant NodePainter old)=>old.shape!=shape||old.color!=color||old.file!=file;
}
class ConnectionPainter extends CustomPainter {
  final List<WorkspaceNode> nodes;final String? selected;final int signature;
  ConnectionPainter(this.nodes,this.selected):signature=Object.hashAll(nodes.map((n)=>Object.hash(n.id,n.parentId,n.x,n.y,n.size)));
  @override void paint(Canvas canvas,Size size) {
    final byId={for(final n in nodes)n.id:n};
    final grid=<(int,int),List<WorkspaceNode>>{};for(final n in nodes){grid.putIfAbsent(((n.x/160).floor(),(n.y/160).floor()),()=>[]).add(n);}
    for(final n in nodes){final p=byId[n.parentId];if(p==null)continue;
      final a=p.position+Offset(p.size/2,0),b=n.position-Offset(n.size/2,0);var middle=(a.dx+b.dx)/2;
      // Detour around unrelated node bounds; the cost scales with visible nodes.
      final gx=(middle/160).floor(),gy=((a.dy+b.dy)/320).floor();
      final obstacles=[for(var x=gx-1;x<=gx+1;x++)for(var y=gy-1;y<=gy+1;y++)...?grid[(x,y)]];
      for(final obstacle in obstacles){if(obstacle.id==p.id||obstacle.id==n.id)continue;
        final bounds=Rect.fromCenter(center:obstacle.position,width:obstacle.size+35,height:obstacle.size+65);
        if(bounds.contains(Offset(middle,(a.dy+b.dy)/2)))middle=bounds.right+28;}
      final path=Path()..moveTo(a.dx,a.dy)..cubicTo(middle,a.dy,middle,b.dy,b.dx,b.dy);
      canvas.drawPath(path,Paint()..color=opticalBlue.withValues(alpha:p.id==selected||n.id==selected? .95:.4)..style=PaintingStyle.stroke..strokeWidth=2);
    }
  }
  @override bool shouldRepaint(covariant ConnectionPainter old)=>old.signature!=signature||old.selected!=selected;
}
