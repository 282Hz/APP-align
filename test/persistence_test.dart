import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:align_notes/models/workspace.dart';
import 'package:align_notes/services/local_store.dart';
import 'package:align_notes/services/workspace_controller.dart';

class DelayedStore extends LocalStore {
  final snapshots=<Map<String,dynamic>>[];
  final gates=<Completer<void>>[];
  DelayedStore():super(Directory.systemTemp);

  @override
  Future<void> save(WorkspaceData data) {
    snapshots.add(jsonDecode(jsonEncode(data.toJson())) as Map<String,dynamic>);
    final gate=Completer<void>();
    gates.add(gate);
    return gate.future;
  }
}

void main() {
  test('overlapping lifecycle flushes wait for edits made during a save',()async {
    final store=DelayedStore();
    final c=WorkspaceController(WorkspaceData(),store:store);
    addTearDown(c.dispose);
    c.setting('marker','first');
    final first=c.flush();
    c.setting('marker','latest');
    final second=c.flush();
    expect(identical(first,second),isTrue);
    expect(c.saving,isTrue);
    expect(store.snapshots.single['settings']['marker'],'first');
    store.gates.first.complete();
    await Future<void>.delayed(Duration.zero);
    expect(store.snapshots,hasLength(2));
    expect(store.snapshots.last['settings']['marker'],'latest');
    expect(c.saving,isTrue);
    store.gates.last.complete();
    await second;
    expect(c.saving,isFalse);
    expect(c.saveError,isNull);
    // Scroll/zoom state may be updated without notifying during a gesture.
    c.session['scroll']={'document':240};
    final direct=c.flush();
    expect(store.snapshots.last['session']['scroll']['document'],240);
    store.gates.last.complete();
    await direct;
    expect(store.snapshots,hasLength(3));
  });

  test('failed saves stay dirty and can be retried',()async {
    final store=DelayedStore();
    final c=WorkspaceController(WorkspaceData(),store:store);
    addTearDown(c.dispose);
    c.setting('marker','keep');
    final failed=c.flush();
    store.gates.first.completeError(const FileSystemException('disk full'));
    await failed;
    expect(c.saveError,contains('disk full'));
    final retry=c.flush();
    expect(store.snapshots.last['settings']['marker'],'keep');
    store.gates.last.complete();
    await retry;
    expect(c.saveError,isNull);
  });

  test('an in-flight save can finish after the controller is disposed',()async {
    final store=DelayedStore();
    final c=WorkspaceController(WorkspaceData(),store:store);
    final pending=c.flush();
    c.dispose();
    store.gates.single.complete();
    await pending;
    expect(c.saving,isFalse);
  });

  test('checksum recovery remains writable and preserves the recovered generation',()async {
    final dir=await Directory.systemTemp.createTemp('align-recovery-');
    addTearDown(()=>dir.delete(recursive:true));
    final store=LocalStore(dir), data=WorkspaceData();
    final doc=NoteDocument(title:'Recovery');
    data.documents[doc.id]=doc;
    doc.pages.single.script='retained';
    await store.save(data);
    doc.pages.single.script='corrupted';
    await store.save(data);
    final file=File('${dir.path}/workspace.0.json');
    final envelope=jsonDecode(await file.readAsString()) as Map<String,dynamic>;
    envelope['sha256']='invalid';
    await file.writeAsString(jsonEncode(envelope));
    final reopened=LocalStore(dir);
    final restored=await reopened.load();
    expect(reopened.recovered,isTrue);
    expect(restored.documents[doc.id]!.pages.single.script,'retained');
    restored.documents[doc.id]!.pages.single.script='continued';
    await reopened.save(restored);
    expect((await LocalStore(dir).load()).documents[doc.id]!.pages.single.script,'continued');
  });

  test('a save captures the page before later in-memory edits',()async {
    final dir=await Directory.systemTemp.createTemp('align-snapshot-');
    addTearDown(()=>dir.delete(recursive:true));
    final store=LocalStore(dir), data=WorkspaceData();
    final doc=NoteDocument(title:'Snapshot');
    data.documents[doc.id]=doc;
    doc.pages.single.script='captured';
    final save=store.save(data);
    doc.pages.single.script='later';
    await save;
    expect((await LocalStore(dir).load()).documents[doc.id]!.pages.single.script,'captured');
  });
}
