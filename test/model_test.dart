import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:align_notes/core/ink_engine.dart';
import 'package:align_notes/models/workspace.dart';
import 'package:align_notes/services/local_store.dart';
import 'package:align_notes/services/workspace_controller.dart';

void main() {
  test('held pen preserves line direction and rejects an open zigzag', () {
    InkStroke ink(List<(double, double)> coords) => InkStroke(
      tool: InkTool.pen,
      color: 0xff29333d,
      width: 2,
      points: [
        for (final (i, point) in coords.indexed)
          InkPoint(point.$1, point.$2, .5, i * 10),
      ],
    );
    final line = InkEngine.heldShape(
      ink([(90, 20), (72, 32), (54, 45), (36, 57), (18, 70)]),
    );
    expect(line?.shape, 'line');
    expect(line!.vertices.first.dx, 1);
    expect(line.vertices.last.dx, 0);
    expect(
      InkEngine.heldShape(ink([(0, 0), (10, 25), (20, 0), (30, 25), (40, 0)])),
      isNull,
    );
    final triangle = InkEngine.heldShape(
      ink([(0, 0), (30, 0), (60, 0), (48, 24), (36, 48), (18, 24), (0, 0)]),
    );
    expect(triangle?.shape, 'triangle');
    expect(
      triangle!.vertices.any((point) => (point.dx - .6).abs() < .01),
      isTrue,
    );
    triangle.corners = [0, 3, 5];
    final restored = PageObject.fromJson(triangle.toJson());
    expect(restored.vertices, triangle.vertices);
    expect(restored.corners, [0, 3, 5]);
  });

  test(
    'page duplication remaps animation IDs, clears bookmark, preserves notes',
    () {
      final o = PageObject(text: '연구'),
          p = NotePage(bookmark: 'Figure', script: '대본');
      p.objects.add(o);
      p.effects.add(PageEffect(objectId: o.id));
      final duplicate = p.duplicate();
      expect(duplicate.id, isNot(p.id));
      expect(duplicate.bookmark, isNull);
      expect(duplicate.script, '대본');
      expect(duplicate.effects.single.objectId, duplicate.objects.single.id);
      expect(duplicate.objects.single.id, isNot(o.id));
      final blank = p.duplicate(content: false);
      expect(blank.objects.single.text, isEmpty);
      expect(blank.script, isEmpty);
      expect(blank.effects, isEmpty);
    },
  );
  test('delta encoding preserves pressure and relative time', () {
    final stroke = InkStroke(
      tool: InkTool.pen,
      color: 0xff29333d,
      width: 2,
      points: [
        const InkPoint(10, 30, .4, 100),
        const InkPoint(10.25, 31, .7, 110),
      ],
    );
    final copy = InkStroke.fromJson(jsonDecode(jsonEncode(stroke.toJson())));
    expect(copy.points.last.x, 10.25);
    expect(copy.points.last.t, 110);
    expect(copy.points.last.p, closeTo(.7, .001));
  });
  test('folder descendants translate together and cycles are forbidden', () {
    final c = WorkspaceController(WorkspaceData());
    final root = c.addFolder('a');
    final child = c.addFolder('b', parent: root.id);
    final leaf = c.addFolder('c', parent: child.id);
    final relative = leaf.position - root.position;
    c.moveNode(root.id, const Offset(50, 60));
    expect(leaf.position - root.position, relative);
    expect(c.canReparent(root.id, leaf.id), false);
    final size = child.size, rotation = child.rotation;
    c.autoLayout(root.id);
    expect(child.size, size);
    expect(child.rotation, rotation);
    expect(leaf.position - child.position, isNot(Offset.zero));
    c.undoMap();
    expect(leaf.id, isNotEmpty);
    c.dispose();
  });
  test('partial eraser splits a stroke and undo is document specific', () {
    final stroke = InkStroke(
      tool: InkTool.pen,
      color: 0xff000000,
      width: 1,
      points: [for (var i = 0; i < 20; i++) InkPoint(i.toDouble(), 10, .5, i)],
    );
    final parts = InkEngine.erase([stroke], const Offset(10, 10), 2);
    expect(parts.length, 2);
    expect(
      parts.every((s) => s.points.every((p) => (p.x - 10).abs() > 2)),
      true,
    );
    final c = WorkspaceController(WorkspaceData());
    final a = c.addDocument('a');
    c.mutatePage((p) => p.script = 'a');
    final b = c.addDocument('b');
    c.mutatePage((p) => p.script = 'b');
    c.undo();
    expect(c.active!.pages.single.script, isEmpty);
    c.openDocument(a.id);
    expect(c.active!.pages.single.script, 'a');
    c.undo();
    expect(c.active!.pages.single.script, isEmpty);
    expect(b.id, isNot(a.id));
    c.dispose();
  });
  test('atomic generations recover from latest manifest corruption', () async {
    final dir = await Directory.systemTemp.createTemp('align-store-test-');
    try {
      final store = LocalStore(dir), d = WorkspaceData();
      final doc = NoteDocument(title: '저장');
      d.documents[doc.id] = doc;
      d.nodes.add(WorkspaceNode(name: doc.title, documentId: doc.id));
      await store.save(d);
      doc.pages.single.script = 'new';
      await store.save(d);
      await File('${dir.path}/workspace.0.json').writeAsString('interrupted');
      final restored = await LocalStore(dir).load();
      expect(restored.documents[doc.id]!.pages.single.script, isEmpty);
      final blob = await store.putBlob(Uint8List.fromList([1, 2, 3]));
      expect(await File(store.blobPath(blob)).readAsBytes(), [1, 2, 3]);
    } finally {
      await dir.delete(recursive: true);
    }
  });
  test('validation rejects cyclic imported manifests', () {
    final a = WorkspaceNode(name: 'a'), b = WorkspaceNode(name: 'b');
    a.parentId = b.id;
    b.parentId = a.id;
    expect(
      () => WorkspaceData(nodes: [a, b]).validate(),
      throwsFormatException,
    );
  });
}
