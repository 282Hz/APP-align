import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/ids.dart';
import '../core/document_text.dart';
import '../core/document_layout.dart';
import '../models/workspace.dart';
import 'local_store.dart';

class WorkspaceController extends ChangeNotifier {
  WorkspaceData data;
  final LocalStore? store;
  Timer? _saveTimer;
  Future<void>? _flushWork;
  int _revision = 0;
  bool _disposed = false, _flushAgain = false;
  String? saveError;
  bool saving = false;
  final Map<String, List<String>> _undo = {}, _redo = {};
  final _pageSelections = <(String, String), Set<String>>{};
  WorkspaceController(this.data, {this.store}) {
    final grids = session['documentGrids'];
    if (grids is Map) {
      for (final entry in grids.entries) {
        final preset = GridPreset.values
            .where((v) => v.name == entry.value)
            .firstOrNull;
        final doc = data.documents[entry.key];
        if (preset != null && doc != null) {
          for (final p in doc.pages) {
            p.background = preset.square
                ? BackgroundKind.grid
                : BackgroundKind.ruled;
            p.backgroundSpacing = preset.mm * 72 / 25.4;
          }
        }
      }
      session.remove('documentGrids');
    }
  }
  Json get session => data.session;
  Json get settings => data.settings;
  List<String> get tabs =>
      List<String>.from(session['tabs'] ?? [])
          .where(data.documents.containsKey)
          .toList();
  String? get activeId =>
      data.documents.containsKey(session['active']) ? session['active'] : null;
  NoteDocument? get active => data.documents[activeId];
  String? get folderId =>
      data.nodes.any((n) => n.id == session['folder'] && n.isFolder)
      ? session['folder']
      : null;
  bool get inDocuments => session['documents'] == true && active != null;
  bool get leftHand => settings['leftHand'] == true;
  bool get dark => settings['dark'] == true;
  double get bWidth => number(session['bWidth'], 100);
  bool get bVisible => session['bVisible'] != false;
  InkTool get tool {
    final selected = InkTool.values.byName(settings['tool'] ?? 'pen');
    return active?.isPlainText == true && selected != InkTool.hand
        ? InkTool.text
        : selected;
  }

  int get color => settings['color'] ?? 0xff29333d;
  double get width => number(settings['width'], 2.2);
  bool get locked => session['locked'] == true;
  bool get hideInk => session['hideInk'] == true;
  bool get hideBackground => session['hideBackground'] == true;
  bool get laser => active?.isPlainText != true && session['laser'] == true;
  bool get guides => settings['guides'] == true;
  String get shape => settings['shape'] ?? 'rectangle';
  GridPreset? gridFor(String documentId) {
    final value = (session['documentGrids'] as Map?)?[documentId];
    return GridPreset.values
        .where((preset) => preset.name == value)
        .firstOrNull;
  }

  void applyGrid(GridPreset preset, Iterable<String> documentIds) {
    final grids = session['documentGrids'] ??= <String, dynamic>{};
    for (final id in documentIds.where(data.documents.containsKey)) {
      grids[id] = preset.name;
      for (final page in data.documents[id]!.pages) {
        page.background = preset.square
            ? BackgroundKind.grid
            : BackgroundKind.ruled;
        page.backgroundSpacing = preset.mm * 72 / 25.4;
      }
    }
    settings['recentGrid'] = preset.name;
    changed();
  }

  void hideGrid(String documentId) {
    (session['documentGrids'] as Map?)?.remove(documentId);
    session['hideBackground'] = true;
    changed();
  }

  int pageIndex([String? doc]) {
    final d = data.documents[doc ?? activeId];
    if (d == null) return 0;
    final saved = (session['pages'] as Map?)?[d.id];
    return (saved is int ? saved : 0).clamp(0, d.pages.length - 1);
  }

  NotePage? get page => active?.pages[pageIndex()];
  void changed({bool save = true}) {
    if (_disposed) return;
    if (save) _revision++;
    notifyListeners();
    if (save && store != null) {
      _saveTimer?.cancel();
      _saveTimer = Timer(const Duration(milliseconds: 280), flush);
    }
  }

  Future<void> flush() {
    _saveTimer?.cancel();
    if (store == null) return Future.value();
    if (_flushWork != null) {
      _flushAgain = true;
      return _flushWork!;
    }
    saving = true;
    return _flushWork = _saveChanges().whenComplete(() {
      _flushWork = null;
      saving = false;
      if (!_disposed) notifyListeners();
    });
  }

  Future<void> _saveChanges() async {
    try {
      int revision;
      do {
        _flushAgain = false;
        revision = _revision;
        await store!.save(data);
      } while (revision != _revision || _flushAgain);
      saveError = null;
    } catch (e) {
      saveError = '저장 실패: $e';
    }
  }

  DocumentTextController? inlineText;
  PageObject? editingTextObject;
  ({String document, String page, String object, int offset})?
  pendingBodyEditor;
  VoidCallback? commitInlineText, focusInlineText;
  bool inlineFormatting = false;
  final navigatingDocuments = <String>{};
  final manipulatingPointers = <int>{};

  Object? textValue(String key) =>
      inlineText == null ? settings[key] : inlineText!.styleValue(key);

  void textSetting(
    String key,
    Object? value, {
    bool history = true,
    bool notify = true,
  }) {
    if (locked) return;
    final editor = inlineText;
    if (editor != null) {
      final selectedStyle = key == 'fontFamily'
          ? (value ?? 'sans-serif')
          : value;
      if (selectedStyle != null && editor.apply(key, selectedStyle)) {
        if (notify) changed(save: false);
        return;
      }
      editor.base[key] = value;
    }
    if (history &&
        page != null &&
        (editingTextObject == null || editingTextObject!.body))
      checkpoint();
    // A page-only default must not become the fallback of the entire flow.
    if (page != null &&
        session['textScope'] != 'document' &&
        (editingTextObject == null || editingTextObject!.body)) {
      Object? objectValue(PageObject? object) => switch (key) {
        'textSize' => object?.fontSize ?? 18.0,
        'fontFamily' => object?.fontFamily,
        'textColor' => object?.color ?? 0xff29333d,
        'textBackground' => object?.textBackground,
        'textAlign' => object?.align ?? 'left',
        'textLineHeight' => object?.lineHeight ?? 1.35,
        'textBold' => object?.bold ?? false,
        'textItalic' => object?.italic ?? false,
        'textUnderline' => object?.underline ?? false,
        'textStrike' => object?.strike ?? false,
        _ => settings[key],
      };
      for (final other in active!.pages.where((p) => p.id != page!.id)) {
        if (!other.textDefaults.containsKey(key))
          other.textDefaults[key] = objectValue(
            other.objects.where((o) => o.body).firstOrNull,
          );
      }
    }
    settings[key] = value;
    if (page != null &&
        (editingTextObject == null || editingTextObject!.body)) {
      final targets = session['textScope'] == 'document'
          ? active!.pages
          : [page!];
      for (final target in targets) {
        target.textDefaults[key] = value;
        for (final object in target.objects.where((o) => o.body)) {
          applyObjectTextDefaults(object, {key: value});
        }
      }
      if (editor == null && notify) {
        final flows = <String, ({NotePage page, PageObject object})>{};
        for (final target in active!.pages) {
          for (final object in target.objects.where(
            (o) => o.body && o.groupId != null,
          )) {
            flows.putIfAbsent(
              object.groupId!,
              () => (page: target, object: object),
            );
          }
        }
        for (final flow in flows.values) {
          reflowBody(active!, flow.page, joinedBody(active!, flow.object));
        }
      }
    }
    if (notify) changed();
  }

  void toggleTextSetting(String key) =>
      textSetting(key, textValue(key) != true);

  void setting(String key, dynamic value) {
    settings[key] = value;
    changed();
  }

  void state(String key, dynamic value) {
    session[key] = value;
    changed();
  }

  void setPage(int index, [String? id]) {
    final doc = data.documents[id ?? activeId];
    if (doc == null) return;
    (session['pages'] ??= <String, dynamic>{})[doc.id] = index.clamp(
      0,
      doc.pages.length - 1,
    );
    changed();
  }

  static const penTools = [
    InkTool.pen,
    InkTool.fountain,
    InkTool.pencil,
    InkTool.brush,
    InkTool.crayon,
  ];
  static const selectionTools = [InkTool.lasso, InkTool.rectangleSelect];

  InkTool toolGroup(InkTool value) {
    if (penTools.contains(value)) return InkTool.pen;
    if (selectionTools.contains(value)) return InkTool.lasso;
    return value == InkTool.underline ? InkTool.highlighter : value;
  }

  InkTool lastTool(InkTool group) {
    final name = (settings['toolOptions'] as Map?)?[group.name]?['tool'];
    return InkTool.values
            .where(
              (value) =>
                  value.name == name &&
                  toolGroup(value) == group &&
                  value != InkTool.underline,
            )
            .firstOrNull ??
        group;
  }

  Object? inkOption(InkTool group, String key) {
    if (toolGroup(tool) == group) return settings[key];
    final saved = (settings['toolOptions'] as Map?)?[group.name] as Map?;
    return saved?[key] ??
        switch (key) {
          'color' => group == InkTool.highlighter ? 0xfff2d34f : 0xff29333d,
          'width' => group == InkTool.highlighter ? 12.0 : 2.2,
          _ => null,
        };
  }

  void setInkOption(InkTool group, String key, Object value) {
    if (locked) return;
    if (toolGroup(tool) == group) {
      if (key == 'tool') {
        setTool(InkTool.values.byName(value as String));
      } else {
        setting(key, value);
      }
      return;
    }
    final options = settings['toolOptions'] ??= <String, dynamic>{};
    final saved = (options[group.name] as Map?) ?? const {};
    options[group.name] = {...saved, key: value};
    changed();
  }

  InkTool get toolBeforeEraser =>
      InkTool.values
          .where(
            (value) =>
                value != InkTool.eraser &&
                value.name == settings['toolBeforeEraser'],
          )
          .firstOrNull ??
      lastTool(InkTool.pen);

  void setTool(InkTool value) {
    if (active?.isPlainText == true &&
        value != InkTool.text &&
        value != InkTool.hand)
      return;
    final stored = InkTool.values.byName(settings['tool'] ?? 'pen');
    if (stored == value) return;
    if (value == InkTool.eraser) settings['toolBeforeEraser'] = tool.name;
    final group = toolGroup(value);
    final previous = toolGroup(stored);
    final options = settings['toolOptions'] ??= <String, dynamic>{};
    options[previous.name] = {
      'tool': stored.name,
      'color': color,
      'width': width,
    };
    if (previous != group) {
      final last = options[group.name] as Map?;
      settings['color'] =
          last?['color'] ??
          (group == InkTool.highlighter ? 0xfff2d34f : 0xff29333d);
      settings['width'] =
          last?['width'] ?? (group == InkTool.highlighter ? 12.0 : 2.2);
    }
    settings['tool'] = value.name;
    changed();
  }

  List<ToolPreset> get presets => (settings['presets'] as List? ?? [])
      .map((v) => ToolPreset.fromJson(Map<String, dynamic>.from(v)))
      .toList();
  static const _presetKeys = {
    InkTool.pen: ['penPressure', 'autoUnderline'],
    InkTool.highlighter: ['highlightOpacity', 'highlightAuto'],
    InkTool.text: [
      'fontFamily',
      'textColor',
      'textBackground',
      'textSize',
      'textBold',
      'textItalic',
      'textUnderline',
      'textStrike',
      'textAlign',
      'textLineHeight',
    ],
    InkTool.shape: [
      'shape',
      'shapeFill',
      'shapeStroke',
      'shapeFillColor',
      'shapeSize',
      'shapeFillet',
      'shapeRotation',
    ],
  };

  ToolPreset get currentPreset {
    final keys = _presetKeys[toolGroup(tool)] ?? const [];
    return ToolPreset(
      tool,
      tool == InkTool.text
          ? textValue('textColor') as int? ?? 0xff29333d
          : color,
      tool == InkTool.text ? number(textValue('textSize'), 18) : width,
      options: {
        for (final key in keys)
          if (tool == InkTool.text)
            key:
                textValue(key) ??
                switch (key) {
                  'fontFamily' => 'sans-serif',
                  'textColor' => 0xff29333d,
                  'textBackground' => 0,
                  'textSize' => 18.0,
                  'textAlign' => 'left',
                  'textLineHeight' => 1.35,
                  _ => false,
                }
          else if (settings[key] != null)
            key: settings[key],
      },
    );
  }

  void _savePresets(List<ToolPreset> styles) {
    final favorite = styles.where((value) => value.favorite);
    final recent = styles.where((value) => !value.favorite);
    settings['presets'] = [
      ...favorite,
      for (final group in [
        InkTool.pen,
        InkTool.highlighter,
        InkTool.shape,
        InkTool.text,
      ])
        ...recent.where((value) => toolGroup(value.tool) == group).take(3),
    ].map((value) => value.toJson()).toList();
    changed();
  }

  void rememberTool() {
    final preset = currentPreset;
    if (!_presetKeys.containsKey(toolGroup(preset.tool))) return;
    final styles = presets;
    if (styles.any((item) => item.favorite && item.key == preset.key)) {
      changed();
      return;
    }
    styles.removeWhere((item) => item.key == preset.key);
    _savePresets([preset, ...styles]);
  }

  void favorite(ToolPreset preset) {
    final styles = presets;
    final current = styles.where((item) => item.key == preset.key).firstOrNull;
    final value = ToolPreset.fromJson(preset.toJson())
      ..favorite = !(current?.favorite ?? false);
    styles.removeWhere((item) => item.key == value.key);
    if (value.favorite) {
      styles.add(value);
    } else {
      styles.insert(0, value);
    }
    _savePresets(styles);
  }

  void reorderPreset(ToolPreset moved, ToolPreset before) {
    final styles = presets;
    final moving = styles
        .where((item) => item.favorite && item.key == moved.key)
        .firstOrNull;
    final target = styles
        .where((item) => item.favorite && item.key == before.key)
        .firstOrNull;
    if (moving == null ||
        target == null ||
        moving == target ||
        toolGroup(moving.tool) != toolGroup(target.tool))
      return;
    styles.remove(moving);
    styles.insert(styles.indexOf(target), moving);
    _savePresets(styles);
  }

  void usePreset(ToolPreset preset) {
    setTool(preset.tool);
    if (preset.tool == InkTool.text) {
      if (inlineText == null) checkpoint();
      final entries = preset.options.entries.toList();
      for (final (index, entry) in entries.indexed) {
        textSetting(
          entry.key,
          entry.value,
          history: false,
          notify: index == entries.length - 1,
        );
      }
      rememberTool();
      return;
    }
    for (final key in _presetKeys[toolGroup(preset.tool)] ?? const []) {
      settings.remove(key);
    }
    settings.addAll({
      'color': preset.color,
      'width': preset.width,
      ...preset.options,
    });
    rememberTool();
  }

  void reorderTab(String id, String before) {
    final ordered = tabs;
    if (id == before || !ordered.contains(id) || !ordered.contains(before))
      return;
    ordered.remove(id);
    ordered.insert(ordered.indexOf(before), id);
    state('tabs', ordered);
  }

  static const _documentToolKeys = [
    'tool',
    'color',
    'width',
    'penPressure',
    'autoUnderline',
    'highlightOpacity',
    'highlightAuto',
    'fontFamily',
    'textColor',
    'textSize',
    'textBackground',
    'textBold',
    'textItalic',
    'textUnderline',
    'textStrike',
    'textAlign',
    'textLineHeight',
    'shape',
    'shapeFill',
    'shapeStroke',
    'shapeFillColor',
    'shapeSize',
    'shapeFillet',
    'shapeRotation',
    'toolBeforeEraser',
  ];

  Set<String> selectionFor(String documentId, String pageId) =>
      _pageSelections.putIfAbsent((documentId, pageId), () => <String>{});

  bool clearDocumentSelection() {
    final selection = _pageSelections.entries
        .where((entry) => entry.key.$1 == activeId && entry.value.isNotEmpty)
        .toList();
    if (selection.isEmpty) return false;
    for (final entry in selection) {
      entry.value.clear();
    }
    changed(save: false);
    return true;
  }

  void _activateDocument(String? id) {
    if (activeId == id) return;
    commitInlineText?.call();
    final remembered = session['documentTools'] ??= <String, dynamic>{};
    if (activeId case final previous?) {
      remembered[previous] = {
        for (final key in _documentToolKeys)
          if (settings.containsKey(key)) key: settings[key],
        'category': session['toolCategory'],
        'laser': session['laser'] == true,
      };
    }
    if (id != null && remembered[id] is Map) {
      final snapshot = remembered[id] as Map;
      for (final key in _documentToolKeys) {
        if (snapshot.containsKey(key)) {
          settings[key] = snapshot[key];
        } else {
          settings.remove(key);
        }
      }
      session['toolCategory'] = snapshot['category'];
      session['laser'] = snapshot['laser'] == true;
    }
    session['active'] = id;
  }

  void openDocument(String id) {
    if (!data.documents.containsKey(id)) return;
    final list = tabs;
    if (!list.contains(id))
      list.insert(
        activeId == null ? list.length : list.indexOf(activeId!) + 1,
        id,
      );
    _activateDocument(id);
    session.addAll({'tabs': list, 'documents': true});
    changed();
  }

  void activate(String id) {
    if (activeId != id) {
      _activateDocument(id);
      changed();
    }
  }

  void closeDocument(String id) {
    final list = tabs;
    final index = list.indexOf(id);
    list.remove(id);
    session['tabs'] = list;
    if (session['split'] == id ||
        (session['splitPair'] as List? ?? []).contains(id)) {
      session.remove('split');
      session.remove('splitPair');
    }
    if (activeId == id)
      _activateDocument(
        list.isEmpty ? null : list[index.clamp(0, list.length - 1)],
      );
    _pageSelections.removeWhere((key, _) => key.$1 == id);
    if (list.isEmpty) session['documents'] = false;
    changed();
  }

  void focusFolder(String? id) {
    commitInlineText?.call();
    session.addAll({'folder': id, 'documents': false, 'freeExplore': false});
    changed();
  }

  WorkspaceNode? node(String? id) =>
      data.nodes.where((n) => n.id == id).firstOrNull;
  List<WorkspaceNode> children(String? id) =>
      data.nodes.where((n) => n.parentId == id).toList();
  List<WorkspaceNode> descendants(String id) {
    final result = <WorkspaceNode>[], pending = [id], seen = <String>{};
    final index = <String?, List<WorkspaceNode>>{};
    for (final n in data.nodes) {
      index.putIfAbsent(n.parentId, () => []).add(n);
    }
    while (pending.isNotEmpty) {
      final p = pending.removeLast();
      if (!seen.add(p)) continue;
      final direct = index[p] ?? <WorkspaceNode>[];
      result.addAll(direct);
      pending.addAll(direct.where((v) => v.isFolder).map((v) => v.id));
    }
    return result;
  }

  bool canReparent(String id, String? target) =>
      id != target &&
      !descendants(id).any((n) => n.id == target) &&
      (target == null || node(target)?.isFolder == true);
  void moveNode(String id, Offset delta) {
    final n = node(id);
    if (n == null) return;
    for (final v in [n, ...descendants(id)]) {
      v.x += delta.dx;
      v.y += delta.dy;
      v.modified = DateTime.now().millisecondsSinceEpoch;
    }
    changed();
  }

  void reparent(String id, String? target) {
    if (canReparent(id, target)) {
      node(id)!.parentId = target;
      changed();
    }
  }

  final _mapUndo =
      <({List<Json> nodes, Map<String, NoteDocument> documents})>[];
  final _mapOwnedDocuments = <String>{};
  final _mapRedo =
      <({List<Json> nodes, Map<String, NoteDocument> documents})>[];

  ({List<Json> nodes, Map<String, NoteDocument> documents}) _mapSnapshot() => (
    nodes: data.nodes.map((node) => node.toJson()).toList(),
    documents: Map.of(data.documents),
  );

  bool get canUndoMap => _mapUndo.isNotEmpty;
  bool get canRedoMap => _mapRedo.isNotEmpty;

  void checkpointMap() {
    _mapUndo.add(_mapSnapshot());
    if (_mapUndo.length > 20) _mapUndo.removeAt(0);
    _mapRedo.clear();
  }

  void undoMap() => _restoreMap(_mapUndo, _mapRedo);
  void redoMap() => _restoreMap(_mapRedo, _mapUndo);

  void _restoreMap(
    List<({List<Json> nodes, Map<String, NoteDocument> documents})> from,
    List<({List<Json> nodes, Map<String, NoteDocument> documents})> to,
  ) {
    if (from.isEmpty) return;
    to.add(_mapSnapshot());
    final snapshot = from.removeLast();
    final nodes = snapshot.nodes.map(WorkspaceNode.fromJson).toList();
    final restored = nodes
        .map((node) => node.documentId)
        .whereType<String>()
        .toSet();
    final laterDocuments = data.nodes
        .where(
          (node) =>
              node.documentId != null &&
              !_mapOwnedDocuments.contains(node.documentId) &&
              !snapshot.documents.containsKey(node.documentId),
        )
        .toList();
    for (final node in laterDocuments) {
      if (!restored.contains(node.documentId)) {
        nodes.add(
          node
            ..parentId = nodes.any((other) => other.id == node.parentId)
                ? node.parentId
                : null,
        );
      }
    }
    for (final id in data.documents.keys.toList()) {
      if (!restored.contains(id) &&
          !laterDocuments.any((node) => node.documentId == id)) {
        closeDocument(id);
        data.documents.remove(id);
      }
    }
    data.nodes = nodes;
    for (final node in nodes.where((node) => !node.isFolder)) {
      final id = node.documentId!;
      final doc = data.documents[id] ?? snapshot.documents[id];
      if (doc != null) {
        doc.title = node.name;
        data.documents[id] = doc;
      }
    }
    changed();
  }

  void autoLayout(String id) {
    final parent = node(id);
    if (parent == null) return;
    checkpointMap();
    final direct = children(id);
    for (var i = 0; i < direct.length; i++) {
      final target = Offset(
        parent.x + 250 + (i ~/ 5) * 240,
        parent.y + (i % 5 - (math.min(5, direct.length) - 1) / 2) * 155,
      );
      moveNode(direct[i].id, target - direct[i].position);
    }
    changed();
  }

  WorkspaceNode addFolder(
    String name, {
    NodeShape shape = NodeShape.folder,
    int color = 0xfff2d34f,
    List<String>? tags,
    String? parent,
    String emoji = '',
    int? folderColorArgb,
  }) {
    final p = parent ?? folderId;
    final base = node(p)?.position ?? const Offset(500, 450);
    final n = WorkspaceNode(
      name: name,
      parentId: p,
      shape: shape,
      color: color,
      tags: tags,
      emoji: emoji,
      folderColorArgb: folderColorArgb,
      x: base.dx + (p == null ? 0 : 240),
      y: base.dy + children(p).length * 140,
    );
    data.nodes.add(n);
    changed();
    return n;
  }

  NoteDocument addDocument(
    String name, {
    double width = 595.28,
    double height = 841.89,
    List<NotePage>? pages,
  }) {
    final doc = NoteDocument(
      title: name,
      pages: pages ?? [NotePage(width: width, height: height)],
    );
    data.documents[doc.id] = doc;
    final base = node(folderId)?.position ?? const Offset(500, 450);
    data.nodes.add(
      WorkspaceNode(
        name: name,
        documentId: doc.id,
        parentId: folderId,
        x: base.dx + (folderId == null ? 0 : 240),
        y: base.dy + children(folderId).length * 140,
        color: 0xffa8d8ed,
      ),
    );
    openDocument(doc.id);
    return doc;
  }

  void renameNode(WorkspaceNode n, String name) {
    n.name = name;
    n.modified = DateTime.now().millisecondsSinceEpoch;
    if (n.documentId != null) data.documents[n.documentId]?.title = name;
    changed();
  }

  void deleteNode(String id) {
    final n = node(id);
    if (n == null) return;
    final all = [n, ...descendants(id)];
    for (final v in all) {
      if (v.documentId case final documentId?) {
        closeDocument(documentId);
        data.documents.remove(documentId);
        (session['documentTools'] as Map?)?.remove(documentId);
      }
    }
    final ids = all.map((n) => n.id).toSet();
    data.nodes.removeWhere((n) => ids.contains(n.id));
    if (ids.contains(folderId)) session['folder'] = null;
    changed();
  }

  void duplicateNode(String id) {
    final original = node(id);
    if (original == null) return;
    final all = [original, ...descendants(id)],
        mapping = {
          for (final n in [original, ...descendants(id)]) n.id: newId(),
        };
    for (final n in all) {
      final clone = WorkspaceNode.fromJson(n.toJson())
        ..id = mapping[n.id]!
        ..x += 40
        ..y += 40;
      clone.parentId = mapping[n.parentId] ?? n.parentId;
      if (n.id == id) clone.name = '${n.name} 복사';
      if (n.documentId != null) {
        final doc = NoteDocument.fromJson(
          data.documents[n.documentId]!.toJson(),
        )..id = newId();
        doc.pages = doc.pages.map((p) {
          final copy = p.duplicate();
          copy.bookmark = p.bookmark;
          return copy;
        }).toList();
        doc.title = clone.name;
        clone.documentId = doc.id;
        data.documents[doc.id] = doc;
      }
      data.nodes.add(clone);
    }
    changed();
  }

  void checkpoint([String? id]) {
    final doc = data.documents[id ?? activeId];
    if (doc == null) return;
    final list = _undo.putIfAbsent(doc.id, () => []);
    list.add(jsonEncode(doc.toJson()));
    while (list.length > 30 ||
        list.fold<int>(0, (a, b) => a + b.length) > 16 * 1024 * 1024) {
      if (list.length <= 1) break;
      list.removeAt(0);
    }
    _redo[doc.id] = [];
  }

  bool get canUndo => (_undo[activeId]?.isNotEmpty ?? false);
  bool get canRedo => (_redo[activeId]?.isNotEmpty ?? false);
  void undo() {
    _history(_undo, _redo);
  }

  void redo() {
    _history(_redo, _undo);
  }

  void _history(Map<String, List<String>> from, Map<String, List<String>> to) {
    final doc = active;
    if (doc == null || from[doc.id]?.isNotEmpty != true) return;
    final index = pageIndex(doc.id);
    final currentId = doc.pages[index].id;
    to.putIfAbsent(doc.id, () => []).add(jsonEncode(doc.toJson()));
    final restored = NoteDocument.fromJson(
      jsonDecode(from[doc.id]!.removeLast()),
    );
    data.documents[doc.id] = restored;
    final restoredIndex = restored.pages.indexWhere(
      (page) => page.id == currentId,
    );
    setPage(restoredIndex < 0 ? index : restoredIndex, doc.id);
  }

  void mutatePage(
    void Function(NotePage) change, {
    String? documentId,
    String? pageId,
  }) {
    if (locked) return;
    final d = data.documents[documentId ?? activeId];
    if (d == null) return;
    final p = pageId == null
        ? d.pages[pageIndex(d.id)]
        : d.pages.where((p) => p.id == pageId).firstOrNull;
    if (p == null) return;
    checkpoint(d.id);
    change(p);
    changed();
  }

  void addPage({Size? size}) {
    final doc = active;
    if (doc == null || locked) return;
    final index = pageIndex();
    final page = doc.pages[index].duplicate(content: false);
    if (size != null) {
      page.width = size.width;
      page.height = size.height;
      page.quarterTurns = 0;
    }
    checkpoint();
    doc.pages.insert(index + 1, page);
    setPage(index + 1);
  }

  bool replacePageOrder(
    String documentId,
    List<NotePage> original,
    List<NotePage> ordered,
  ) {
    final document = data.documents[documentId];
    if (locked ||
        document == null ||
        document.pages.length != original.length ||
        !List.generate(
          original.length,
          (i) => identical(document.pages[i], original[i]),
        ).every((match) => match)) {
      return false;
    }
    final currentId = document.pages[pageIndex(documentId)].id;
    checkpoint(documentId);
    document.pages = List.of(ordered);
    setPage(ordered.indexWhere((page) => page.id == currentId), documentId);
    return true;
  }

  void duplicatePages(Set<String> ids) {
    final doc = active;
    if (doc == null || locked) return;
    checkpoint();
    for (var i = doc.pages.length - 1; i >= 0; i--)
      if (ids.contains(doc.pages[i].id))
        doc.pages.insert(i + 1, doc.pages[i].duplicate());
    changed();
  }

  void deletePages(Set<String> ids) {
    final doc = active;
    if (doc == null || locked) return;
    checkpoint();
    doc.pages.removeWhere((p) => ids.contains(p.id));
    if (doc.pages.isEmpty) doc.pages.add(NotePage());
    setPage(pageIndex());
    changed();
  }

  void reorderPages(List<String> ids, int index) {
    final d = active;
    if (d == null || locked) return;
    final original = List<NotePage>.of(d.pages);
    final moving = original.where((p) => ids.contains(p.id)).toList();
    if (moving.isEmpty) return;
    final before = original.take(index).where((p) => ids.contains(p.id)).length;
    final ordered = original.where((p) => !ids.contains(p.id)).toList();
    ordered.insertAll((index - before).clamp(0, ordered.length), moving);
    if (original.indexed.every(
      (entry) => identical(entry.$2, ordered[entry.$1]),
    ))
      return;
    replacePageOrder(d.id, original, ordered);
  }

  @override
  void dispose() {
    _disposed = true;
    _saveTimer?.cancel();
    super.dispose();
  }
}
