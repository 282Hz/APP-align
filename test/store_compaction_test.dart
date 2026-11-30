import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:align_notes/models/workspace.dart';
import 'package:align_notes/services/local_store.dart';

Future<List<String>> pageHashes(Directory root) async {
  final result=<String>[];
  for(final slot in [0,1]) {
    final file=File('${root.path}/workspace.$slot.json');
    if(!await file.exists())continue;
    final envelope=jsonDecode(await file.readAsString()) as Map;
    final manifest=jsonDecode(envelope['payload'] as String) as Map;
    for(final doc in (manifest['documents'] as Map).values)result.addAll(List<String>.from(doc['pages']));
  }
  return result;
}
WorkspaceData fixture() {
  final doc=NoteDocument(title:'Recovery');
  return WorkspaceData(documents:{doc.id:doc},nodes:[WorkspaceNode(name:doc.title,documentId:doc.id)]);
}
void main() {
  test('reimporting an existing asset remains pinned after both manifests stop referencing it',()async {
    final root=await Directory.systemTemp.createTemp('align-reimport-pin-');
    try {
      final store=LocalStore(root),data=fixture(),doc=data.documents.values.single;
      final bytes=Uint8List.fromList([11,12,13]),hash=await store.putBlob(bytes);
      doc.metadata['asset']=hash;await store.save(data);
      expect(await store.putBlob(bytes),hash);
      doc.metadata.clear();
      for(var i=0;i<3;i++){doc.pages.single.script='$i';await store.save(data);}
      await store.compact(minimumAge:Duration.zero);
      expect(await File(store.blobPath(hash)).exists(),isTrue);
      final restarted=LocalStore(root);await restarted.load();
      await restarted.compact(minimumAge:Duration.zero);
      expect(await File(store.blobPath(hash)).exists(),isFalse);
    } finally {await root.delete(recursive:true);}
  });

  test('compaction preserves two generations, originals, metadata assets and pending imports',()async {
    final root=await Directory.systemTemp.createTemp('align-compaction-');
    try {
      final store=LocalStore(root),data=fixture(),doc=data.documents.values.single;
      final asset=await store.putBlob(Uint8List.fromList([1,2,3]));
      doc.metadata['referenceAsset']=asset;
      final pending=await store.putBlob(Uint8List.fromList([4,5,6]));
      await store.save(data);final first=(await pageHashes(root)).single;
      doc.pages.single.script='second';await store.save(data);
      final retained=(await pageHashes(root)).toSet();
      doc.pages.single.script='third';await store.save(data);
      await store.compact(minimumAge:Duration.zero);
      expect(await File(store.blobPath(first)).exists(),isFalse);
      for(final hash in (await pageHashes(root)).toSet())expect(await File(store.blobPath(hash)).exists(),isTrue);
      expect(retained.length,2);
      expect(await File(store.blobPath(asset)).exists(),isTrue);
      expect(await File(store.blobPath(pending)).exists(),isTrue);
      final restored=await LocalStore(root).load();
      expect(restored.documents.values.single.pages.single.script,'third');
      await File('${root.path}/workspace.1.json').writeAsString('interrupted');
      final fallback=await LocalStore(root).load();
      expect(fallback.documents.values.single.pages.single.script,'second');
    } finally { await root.delete(recursive:true); }
  });
  test('damaged history disables deletion and old unreferenced blobs are collected after restart',()async {
    final root=await Directory.systemTemp.createTemp('align-compaction-restart-');
    try {
      final firstStore=LocalStore(root),data=fixture();
      final orphan=await firstStore.putBlob(Uint8List.fromList([8,9]));
      await firstStore.save(data);
      final invalid=File('${root.path}/workspace.0.json');
      await invalid.writeAsString('damaged');
      final store=LocalStore(root);await store.load();
      await store.compact(minimumAge:Duration.zero);
      expect(await File(store.blobPath(orphan)).exists(),isTrue);
      await invalid.delete();
      await store.compact(minimumAge:Duration.zero);
      expect(await File(store.blobPath(orphan)).exists(),isFalse);
      expect((await store.load()).documents.values.single.title,'Recovery');
      // A correctly named blob is not implicitly trusted as a valid page.
      final bad=Uint8List.fromList(utf8.encode('not page json')),hash=sha256.convert(bad).toString();
      await File(store.blobPath(hash)).writeAsBytes(bad);
      await File('${root.path}/blobs/unmanaged.pending').writeAsString('partial');
      await store.compact(minimumAge:Duration.zero);
      expect(await File('${root.path}/blobs/unmanaged.pending').exists(),isTrue);
    } finally { await root.delete(recursive:true); }
  });
}
