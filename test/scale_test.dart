import 'package:flutter_test/flutter_test.dart';
import 'package:align_notes/models/workspace.dart';
import 'package:align_notes/services/workspace_controller.dart';

void main(){
  test('a deep 10000-node hierarchy moves iteratively without recursion overflow',(){
    final nodes=<WorkspaceNode>[];String? parent;
    for(var i=0;i<10000;i++){final n=WorkspaceNode(name:'$i',parentId:parent,x:i.toDouble(),y:i.toDouble());nodes.add(n);parent=n.id;}
    final c=WorkspaceController(WorkspaceData(nodes:nodes));final before=nodes.last.x;
    c.moveNode(nodes.first.id,const Offset(10,20));expect(nodes.last.x,before+10);expect(c.descendants(nodes.first.id).length,9999);c.dispose();
  });
  test('100000 ink samples round-trip through compact delta data',(){
    final stroke=InkStroke(tool:InkTool.pen,color:0xff29333d,width:2,points:[for(var i=0;i<100000;i++)InkPoint(i/100,(i%100)/10,.5,i)]);
    final copy=InkStroke.fromJson(stroke.toJson());expect(copy.points.length,100000);expect(copy.points.last.x,999.99);
  });
}
