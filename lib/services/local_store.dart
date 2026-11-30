import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../core/ids.dart';
import '../models/workspace.dart';

// Keep isolate closures outside LocalStore's transaction context: that context
// holds the pending save Future, which cannot be sent to another isolate.
Future<Uint8List> _encodePage(Json page) => Isolate.run(
  () => Uint8List.fromList(utf8.encode(jsonEncode(page))),
);
Future<String> _encodeManifest(Json snapshot) => Isolate.run(() => jsonEncode(snapshot));

/// Immutable blobs and two validated generations. A crash cannot publish a
/// manifest until every page referenced by that manifest has been flushed.
class LocalStore {
  final Directory root;
  Future<void> _queue = Future.value();
  bool recovered = false;
  int _generation = 0;
  LocalStore(this.root);
  static Future<LocalStore> open() async {
    final base = await getApplicationSupportDirectory();
    final store = LocalStore(Directory('${base.path}/AlignNotes'));
    await store.root.create(recursive: true);
    await Directory('${store.root.path}/blobs').create(recursive: true);
    return store;
  }

  String blobPath(String hash) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(hash))
      throw const FormatException('잘못된 파일 경로');
    return '${root.path}/blobs/$hash';
  }

  Future<String> putBlob(Uint8List bytes) async {
    final hash = sha256.convert(bytes).toString();
    final f = File(blobPath(hash));
    if (!await f.exists()) {
      await f.parent.create(recursive: true);
      final pending = File('${f.path}.${newId()}.pending');
      await pending.writeAsBytes(bytes, flush: true);
      if (await f.exists()) {
        await pending.delete();
      } else {
        await pending.rename(f.path);
      }
    }
    return hash;
  }

  Future<WorkspaceData> load() async {
    recovered = false;
    final candidates = <({int generation, Json data})>[];
    bool found = false;
    for (final slot in [0, 1]) {
      try {
        final f = File('${root.path}/workspace.$slot.json');
        if (!await f.exists()) continue;
        found = true;
        final envelope = jsonDecode(await f.readAsString()) as Json;
        final payload = envelope['payload'] as String;
        if (sha256.convert(utf8.encode(payload)).toString() !=
            envelope['sha256']) {
          recovered = true;
          continue;
        }
        candidates.add((
          generation: envelope['generation'] as int,
          data: jsonDecode(payload) as Json,
        ));
      } catch (_) {
        recovered = true;
      }
    }
    candidates.sort((a, b) => b.generation.compareTo(a.generation));
    for (final candidate in candidates) {
      try {
        final j = candidate.data;
        final docs = j['documents'] as Map;
        for (final entry in docs.entries) {
          final doc = entry.value as Json;
          final pages = <Json>[];
          for (final hash in doc['pages'] as List) {
            final bytes = await File(blobPath(hash as String)).readAsBytes();
            if (sha256.convert(bytes).toString() != hash)
              throw const FormatException('페이지 검증 실패');
            pages.add(jsonDecode(utf8.decode(bytes)) as Json);
          }
          doc['pages'] = pages;
        }
        _generation = candidate.generation;
        return WorkspaceData.fromJson(j);
      } catch (_) {
        recovered = true;
      }
    }
    if (found) throw const FormatException('저장 파일을 복구하지 못했습니다. 원본은 보존되어 있습니다.');
    return WorkspaceData();
  }

  Future<void> save(WorkspaceData data) {
    // Capture synchronously so subsequent edits cannot mutate this transaction.
    final snapshot = jsonDecode(jsonEncode(data.toJson())) as Json;
    final result = _queue.then((_) async {
      final docs = snapshot['documents'] as Map;
      for (final doc in docs.values) {
        final hashes = <String>[];
        for (final page in doc['pages'] as List) {
          final encoded = await _encodePage(page as Json);
          hashes.add(await putBlob(encoded));
        }
        doc['pages'] = hashes;
      }
      final payload = await _encodeManifest(snapshot);
      final next = _generation + 1;
      final envelope = jsonEncode({
        'generation': next,
        'sha256': sha256.convert(utf8.encode(payload)).toString(),
        'payload': payload,
      });
      final target = File('${root.path}/workspace.${next % 2}.json');
      final temp = File('${target.path}.pending');
      await temp.writeAsString(envelope, flush: true);
      // Windows cannot rename over an existing file. The other slot remains valid.
      if (await target.exists()) await target.delete();
      await temp.rename(target.path);
      _generation = next;
    });
    _queue = result.catchError((Object _) {});
    return result;
  }

  Future<void> flush() => _queue;
}
