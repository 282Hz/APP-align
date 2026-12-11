import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/ids.dart';

enum NodeShape {
  folder,
  rectangle,
  circle,
  triangle,
  star,
  polygon,
  hexagon,
  donut,
}

enum InkTool {
  hand,
  pen,
  fountain,
  pencil,
  brush,
  crayon,
  highlighter,
  underline,
  eraser,
  lasso,
  rectangleSelect,
  shape,
  text,
  figure,
}

enum BackgroundKind { blank, ruled, grid, dotted, cornell }

enum GridPreset {
  linesNarrow('좁은 줄선', 5, false),
  linesMedium('중간 줄선', 8, false),
  linesWide('넓은 줄선', 12, false),
  gridNarrow('좁은 그리드', 3, true),
  gridMedium('중간 그리드', 5, true),
  gridWide('넓은 그리드', 10, true);

  const GridPreset(this.label, this.mm, this.square);
  final String label;
  final double mm;
  final bool square;
}

enum TextLayout { free, titleBody, body, columns }

enum EffectKind { appear, disappear, fade, move }

enum PageTransition { none, fade, push, wipe, dissolve }

const toolNames = [
  '이동',
  '펜',
  '만년필',
  '연필',
  '붓',
  '크레파스',
  '형광펜',
  '밑줄',
  '지우개',
  '올가미',
  '사각 선택',
  '도형',
  '글자',
  'Figure',
];
const shapeNames = ['폴더', '사각형', '원', '삼각형', '별', '다각형', '육각형', '도넛'];
const backgroundNames = ['무지', '줄', '모눈', '점선', '코넬'];

class WorkspaceNode {
  String id, name;
  String? parentId, documentId;
  String emoji;
  int? folderColorArgb;
  double x, y, size, rotation;
  int color, created, modified;
  NodeShape shape;
  List<String> tags;
  WorkspaceNode({
    String? id,
    required this.name,
    this.parentId,
    this.documentId,
    this.emoji = '',
    this.folderColorArgb,
    this.x = 600,
    this.y = 500,
    this.size = 80,
    this.rotation = 0,
    this.color = 0xfff2d34f,
    this.shape = NodeShape.folder,
    List<String>? tags,
    int? created,
    int? modified,
  }) : id = id ?? newId(),
       tags = tags ?? [],
       created = created ?? DateTime.now().millisecondsSinceEpoch,
       modified = modified ?? DateTime.now().millisecondsSinceEpoch;
  bool get isFolder => documentId == null;
  Offset get position => Offset(x, y);
  Json toJson() => {
    'id': id,
    'name': name,
    'parent': parentId,
    'document': documentId,
    if (emoji.isNotEmpty) 'emoji': emoji,
    if (isFolder && folderColorArgb != null) 'folderColor': folderColorArgb,
    'x': x,
    'y': y,
    'size': size,
    'rotation': rotation,
    'color': color,
    'shape': shape.name,
    'tags': tags,
    'created': created,
    'modified': modified,
  };
  factory WorkspaceNode.fromJson(Json j) => WorkspaceNode(
    id: j['id'],
    name: j['name'],
    parentId: j['parent'],
    documentId: j['document'],
    emoji: j['emoji'] as String? ?? '',
    folderColorArgb: j['document'] == null ? j['folderColor'] as int? : null,
    x: number(j['x']),
    y: number(j['y']),
    size: number(j['size'], 80),
    rotation: number(j['rotation']),
    color: j['color'] ?? 0xfff2d34f,
    shape: NodeShape.values.byName(j['shape'] ?? 'folder'),
    tags: List<String>.from(j['tags'] ?? []),
    created: j['created'],
    modified: j['modified'],
  );
}

class InkPoint {
  final double x, y, p, tilt;
  final int t;
  const InkPoint(this.x, this.y, this.p, this.t, [this.tilt = 0]);
  Offset get offset => Offset(x, y);
}

/// Delta encoding is in hundredths of a PDF point; time is milliseconds.
class InkStroke {
  String id;
  String? groupId;
  InkTool tool;
  int color;
  double width;
  double opacity;
  int? pressure;
  List<InkPoint> points;
  InkStroke({
    String? id,
    this.groupId,
    required this.tool,
    required this.color,
    required this.width,
    this.opacity = .34,
    this.pressure,
    required this.points,
  }) : id = id ?? newId();
  Rect get bounds => points.isEmpty
      ? Rect.zero
      : Rect.fromLTRB(
          points.map((p) => p.x).reduce(math.min),
          points.map((p) => p.y).reduce(math.min),
          points.map((p) => p.x).reduce(math.max),
          points.map((p) => p.y).reduce(math.max),
        ).inflate(width / 2);
  Json toJson() {
    int x = 0, y = 0, t = 0;
    final data = <List<int>>[];
    for (final p in points) {
      final nx = (p.x * 100).round(), ny = (p.y * 100).round();
      data.add([
        nx - x,
        ny - y,
        (p.p * 1024).round(),
        p.t - t,
        (p.tilt * 1000).round(),
      ]);
      x = nx;
      y = ny;
      t = p.t;
    }
    return {
      'id': id,
      'group': groupId,
      'tool': tool.name,
      'color': color,
      'width': width,
      if (opacity != .34) 'opacity': opacity,
      'delta': data,
    };
  }

  factory InkStroke.fromJson(Json j) {
    int x = 0, y = 0, t = 0;
    final points = <InkPoint>[];
    for (final row in j['delta'] as List) {
      x += row[0] as int;
      y += row[1] as int;
      t += row[3] as int;
      points.add(
        InkPoint(
          x / 100,
          y / 100,
          (row[2] as num) / 1024,
          t,
          row.length > 4 ? (row[4] as num) / 1000 : 0,
        ),
      );
    }
    return InkStroke(
      id: j['id'],
      groupId: j['group'],
      tool: InkTool.values.byName(j['tool']),
      color: j['color'],
      width: number(j['width'], 2),
      opacity: number(j['opacity'], .34).clamp(0, 1),
      pressure: j['pressure'] as int?,
      points: points,
    );
  }
}

class DocumentTextRun {
  const DocumentTextRun(this.start, this.end, this.style);

  final int start, end;
  final Map<String, Object> style;

  Json toJson() => {'start': start, 'end': end, 'style': style};

  static DocumentTextRun? fromJson(Object? value) {
    if (value is! Map ||
        value['start'] is! int ||
        value['end'] is! int ||
        value['style'] is! Map)
      return null;
    final start = value['start'] as int;
    final end = value['end'] as int;
    if (start < 0 || end <= start) return null;
    final style = <String, Object>{};
    for (final MapEntry(:key, :value) in (value['style'] as Map).entries) {
      if (key is! String) continue;
      if (const {
                'textBold',
                'textItalic',
                'textUnderline',
                'textStrike',
              }.contains(key) &&
              value is bool ||
          const {'textColor', 'textBackground'}.contains(key) && value is int ||
          key == 'fontFamily' && value is String ||
          key == 'textSize' &&
              value is num &&
              value.isFinite &&
              value >= 8 &&
              value <= 72) {
        style[key] = value as Object;
      }
    }
    return style.isEmpty ? null : DocumentTextRun(start, end, style);
  }
}

class PageObject {
  String id, kind, text, shape;
  String? asset, groupId, fontFamily;
  double x, y, width, height, rotation, fontSize, lineWidth;
  int color;
  int? fillColor, textBackground;
  String align;
  Rect? sourceRect;
  String lineStyle;
  List<Offset> vertices;
  List<double> corners;
  double? fillet;
  List<DocumentTextRun> textRuns;
  bool collapsed, annotation, body, freeAngle;
  bool bold, italic, underline, strike;
  double lineHeight;
  bool get customText =>
      bold ||
      italic ||
      underline ||
      strike ||
      lineHeight != 1.35 ||
      fontFamily != null ||
      textBackground != null ||
      textRuns.isNotEmpty;
  bool get acceptsFillet =>
      !const {'line', 'arrow', 'circle', 'ellipse'}.contains(shape);
  bool get customShape =>
      vertices.isNotEmpty ||
      corners.isNotEmpty ||
      (fillet ?? 0) > 0 ||
      lineStyle != 'solid' ||
      shape == 'ellipse' ||
      shape == 'square';
  PageObject({
    String? id,
    this.kind = 'text',
    this.fontFamily,
    this.text = '',
    this.shape = 'rectangle',
    this.asset,
    this.groupId,
    this.x = 60,
    this.y = 60,
    this.width = 250,
    this.height = 90,
    this.rotation = 0,
    this.fontSize = 18,
    this.lineWidth = 2,
    this.color = 0xff29333d,
    this.fillColor,
    this.textBackground,
    this.align = 'left',
    this.sourceRect,
    this.lineStyle = 'solid',
    this.freeAngle = false,
    this.body = false,
    this.collapsed = false,
    this.annotation = false,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.lineHeight = 1.35,
    List<Offset>? vertices,
    List<double>? corners,
    this.fillet,
    List<DocumentTextRun>? textRuns,
  }) : id = id ?? newId(),
       vertices = vertices ?? [],
       corners = corners ?? [],
       textRuns = textRuns ?? [];
  bool get hasRasterAppearance =>
      asset != null && (kind == 'image' || kind == 'equation');
  Rect get rect => Rect.fromLTWH(x, y, width, height);
  Json toJson() => {
    'id': id,
    'kind': kind,
    'text': text,
    'shape': shape,
    'asset': asset,
    'fontFamily': fontFamily,
    'group': groupId,
    'x': x,
    'y': y,
    'w': width,
    'h': height,
    'rotation': rotation,
    'fontSize': fontSize,
    'lineWidth': lineWidth,
    'color': color,
    if (fillColor != null) 'fillColor': fillColor,
    if (textBackground != null) 'textBackground': textBackground,
    'align': align,
    if (body) 'body': true,
    if (kind == 'shape') 'freeAngle': freeAngle,
    if (collapsed) 'collapsed': true,
    if (annotation) 'annotation': true,
    if (bold) 'bold': true,
    if (italic) 'italic': true,
    if (underline) 'underline': true,
    if (strike) 'strike': true,
    if (lineHeight != 1.35) 'lineHeight': lineHeight,
    if (textRuns.isNotEmpty)
      'textRuns': [for (final run in textRuns) run.toJson()],
    if (lineStyle != 'solid') 'lineStyle': lineStyle,
    if (vertices.isNotEmpty)
      'vertices': [
        for (final v in vertices) [v.dx, v.dy],
      ],
    if (corners.isNotEmpty) 'corners': corners,
    if (fillet != null) 'fillet': fillet,
    if (sourceRect != null)
      'sourceRect': [
        sourceRect!.left,
        sourceRect!.top,
        sourceRect!.width,
        sourceRect!.height,
      ],
  };
  factory PageObject.fromJson(Json j) => PageObject(
    id: j['id'],
    kind: j['kind'],
    text: j['text'] ?? '',
    shape: j['shape'] ?? 'rectangle',
    asset: j['asset'],
    fontFamily: j['fontFamily'],
    groupId: j['group'],
    x: number(j['x']),
    y: number(j['y']),
    width: number(j['w'], 250),
    height: number(j['h'], 90),
    rotation: number(j['rotation']),
    fontSize: number(j['fontSize'], 18),
    lineWidth: number(j['lineWidth'], 2),
    color: j['color'] ?? 0xff29333d,
    fillColor: j['fillColor'] as int?,
    textBackground: j['textBackground'] as int?,
    align: j['align'] ?? 'left',
    freeAngle: j['freeAngle'] as bool? ?? true,
    body: j['body'] == true,
    collapsed: j['collapsed'] == true,
    annotation: j['annotation'] == true,
    bold: j['bold'] == true,
    italic: j['italic'] == true,
    underline: j['underline'] == true,
    strike: j['strike'] == true,
    lineHeight: number(j['lineHeight'], 1.35),
    textRuns: (j['textRuns'] is List ? j['textRuns'] as List : const [])
        .map(DocumentTextRun.fromJson)
        .whereType<DocumentTextRun>()
        .toList(),
    lineStyle: j['lineStyle'] as String? ?? 'solid',
    vertices: [
      for (final v in j['vertices'] as List? ?? const [])
        Offset(number(v[0]), number(v[1])),
    ],
    corners: [
      for (final value in j['corners'] as List? ?? const []) number(value),
    ],
    fillet: j['fillet'] == null
        ? null
        : number(j['fillet']).clamp(0.0, double.infinity),
    sourceRect: j['sourceRect'] == null
        ? null
        : Rect.fromLTWH(
            number(j['sourceRect'][0]),
            number(j['sourceRect'][1]),
            number(j['sourceRect'][2]),
            number(j['sourceRect'][3]),
          ),
  );
}

class PageEffect {
  String id, objectId;
  EffectKind kind;
  bool automatic;
  int milliseconds;
  PageEffect({
    String? id,
    required this.objectId,
    this.kind = EffectKind.appear,
    this.automatic = false,
    this.milliseconds = 650,
  }) : id = id ?? newId();
  Json toJson() => {
    'id': id,
    'object': objectId,
    'kind': kind.name,
    'auto': automatic,
    if (milliseconds != 650) 'milliseconds': milliseconds,
  };
  factory PageEffect.fromJson(Json j) => PageEffect(
    id: j['id'],
    objectId: j['object'],
    kind: EffectKind.values.byName(j['kind']),
    automatic: j['auto'] ?? false,
    milliseconds: (j['milliseconds'] as int? ?? 650).clamp(150, 2500),
  );
}

class NotePage {
  String id, script, recognizedText;
  PageTransition transition;
  bool transitionEdited;
  int transitionMilliseconds;
  String? source, bookmark;
  int sourcePage, quarterTurns, paperColor;
  double width,
      height,
      sourceWidth,
      sourceHeight,
      sourceScale,
      sourceX,
      sourceY;
  BackgroundKind background;
  TextLayout layout;
  int columns;
  double columnGap, margin, backgroundSpacing;
  Json textDefaults;
  List<InkStroke> strokes;
  List<PageObject> objects;
  List<PageEffect> effects;
  NotePage({
    String? id,
    this.source,
    this.sourcePage = 0,
    this.quarterTurns = 0,
    this.width = 595.28,
    this.height = 841.89,
    double? sourceWidth,
    double? sourceHeight,
    this.sourceScale = 1,
    this.sourceX = 0,
    this.sourceY = 0,
    this.background = BackgroundKind.blank,
    this.layout = TextLayout.body,
    this.columns = 1,
    this.columnGap = 20,
    this.margin = 40,
    this.backgroundSpacing = 22,
    Json? textDefaults,
    this.paperColor = 0xffffffff,
    this.bookmark,
    this.script = '',
    this.recognizedText = '',
    this.transition = PageTransition.none,
    this.transitionEdited = false,
    this.transitionMilliseconds = 500,
    List<InkStroke>? strokes,
    List<PageObject>? objects,
    List<PageEffect>? effects,
  }) : id = id ?? newId(),
       sourceWidth = sourceWidth ?? width,
       sourceHeight = sourceHeight ?? height,
       textDefaults = textDefaults ?? {},
       strokes = strokes ?? [],
       objects = objects ?? [],
       effects = effects ?? [];
  double get displayWidth => quarterTurns.isOdd ? height : width;
  double get displayHeight => quarterTurns.isOdd ? width : height;
  Json toJson() => {
    'id': id,
    'source': source,
    'sourcePage': sourcePage,
    'rotation': quarterTurns,
    'width': width,
    'height': height,
    'sourceWidth': sourceWidth,
    'sourceHeight': sourceHeight,
    'sourceScale': sourceScale,
    'sourceX': sourceX,
    'sourceY': sourceY,
    'background': background.name,
    'layout': layout.name,
    'columns': columns,
    'columnGap': columnGap,
    'margin': margin,
    'backgroundSpacing': backgroundSpacing,
    'textDefaults': textDefaults,
    'paperColor': paperColor,
    'bookmark': bookmark,
    'script': script,
    if (transition != PageTransition.none) 'transition': transition.name,
    if (transitionEdited) 'transitionEdited': true,
    if (transitionMilliseconds != 500)
      'transitionMilliseconds': transitionMilliseconds,
    'recognizedText': recognizedText,
    'strokes': strokes.map((v) => v.toJson()).toList(),
    'objects': objects.map((v) => v.toJson()).toList(),
    'effects': effects.map((v) => v.toJson()).toList(),
  };
  factory NotePage.fromJson(Json j) => NotePage(
    id: j['id'],
    source: j['source'],
    sourcePage: j['sourcePage'] ?? 0,
    quarterTurns: j['rotation'] ?? 0,
    width: number(j['width'], 595.28),
    height: number(j['height'], 841.89),
    sourceWidth: number(j['sourceWidth'], number(j['width'], 595.28)),
    sourceHeight: number(j['sourceHeight'], number(j['height'], 841.89)),
    sourceScale: number(j['sourceScale'], 1),
    sourceX: number(j['sourceX']),
    sourceY: number(j['sourceY']),
    background: BackgroundKind.values.byName(j['background'] ?? 'blank'),
    layout: TextLayout.values.byName(j['layout'] ?? 'body'),
    columns: (j['columns'] as int? ?? (j['layout'] == 'columns' ? 2 : 1)).clamp(
      1,
      8,
    ),
    columnGap: number(j['columnGap'], 20).clamp(0, 100),
    margin: number(j['margin'], 40).clamp(8, 140),
    backgroundSpacing: number(j['backgroundSpacing'], 22).clamp(4, 100),
    textDefaults: Map<String, dynamic>.from(j['textDefaults'] as Map? ?? {}),
    paperColor: j['paperColor'] ?? 0xffffffff,
    bookmark: j['bookmark'],
    script: j['script'] ?? '',
    transitionEdited: j['transitionEdited'] == true,
    transition:
        PageTransition.values
            .where((item) => item.name == j['transition'])
            .firstOrNull ??
        PageTransition.none,
    transitionMilliseconds:
        (j['transitionMilliseconds'] as num?)?.toInt().clamp(0, 60000) ?? 500,
    recognizedText: j['recognizedText'] ?? '',
    strokes: (j['strokes'] as List? ?? [])
        .map((v) => InkStroke.fromJson(Map<String, dynamic>.from(v)))
        .toList(),
    objects: (j['objects'] as List? ?? [])
        .map((v) => PageObject.fromJson(Map<String, dynamic>.from(v)))
        .toList(),
    effects: (j['effects'] as List? ?? [])
        .map((v) => PageEffect.fromJson(Map<String, dynamic>.from(v)))
        .toList(),
  );
  NotePage duplicate({bool content = true}) {
    final page = NotePage.fromJson(toJson())
      ..id = newId()
      ..bookmark = null;
    if (!content) {
      page.strokes.clear();
      page.effects.clear();
      page.script = '';
      page.recognizedText = '';
      page.source = null;
      page.objects = page.objects.where((o) => o.kind == 'text').toList();
      for (final o in page.objects) {
        o.id = newId();
        o.text = '';
        o.textRuns.clear();
        o.groupId = o.body ? newId() : null;
      }
    } else {
      final ids = <String, String>{};
      final groups = <String, String>{};
      for (final s in page.strokes) {
        s.id = newId();
        if (s.groupId != null)
          s.groupId = groups.putIfAbsent(s.groupId!, newId);
      }
      for (final o in page.objects) {
        final old = o.id;
        o.id = newId();
        ids[old] = o.id;
        if (o.groupId != null)
          o.groupId = groups.putIfAbsent(o.groupId!, newId);
      }
      for (final e in page.effects) {
        e.id = newId();
        e.objectId = ids[e.objectId] ?? e.objectId;
      }
    }
    return page;
  }
}

class NoteDocument {
  String id, title;
  List<NotePage> pages;
  Json metadata;
  NoteDocument({
    String? id,
    required this.title,
    List<NotePage>? pages,
    Json? metadata,
  }) : id = id ?? newId(),
       pages = pages ?? [NotePage()],
       metadata = metadata ?? {};
  String? get sourceExtension {
    final extension = (metadata['originalFormat'] as String?)?.toLowerCase();
    if (const {
      'txt',
      'pdf',
      'pptx',
      'png',
      'jpg',
      'jpeg',
    }.contains(extension)) {
      return extension;
    }
    if (metadata['originalText'] is String) return 'txt';
    if (metadata['originalPresentation'] is String) return 'pptx';
    return null;
  }

  bool get isPlainText => sourceExtension == 'txt';
  bool get isPdf => sourceExtension == 'pdf';
  bool get isImage => const {'png', 'jpg', 'jpeg'}.contains(sourceExtension);
  bool get supportsSlides =>
      sourceExtension == null || sourceExtension == 'pptx';

  Json toJson() => {
    'id': id,
    'title': title,
    'pages': pages.map((v) => v.toJson()).toList(),
    'metadata': metadata,
  };
  factory NoteDocument.fromJson(Json j) => NoteDocument(
    id: j['id'],
    title: j['title'],
    pages: (j['pages'] as List)
        .map((v) => NotePage.fromJson(Map<String, dynamic>.from(v)))
        .toList(),
    metadata: Map<String, dynamic>.from(j['metadata'] ?? {}),
  );
}

class ToolPreset {
  InkTool tool;
  int color;
  double width;
  bool favorite;
  final Json options;
  ToolPreset(
    this.tool,
    this.color,
    this.width, {
    this.favorite = false,
    this.options = const {},
  });
  String get key =>
      '${tool.name}:$color:$width:${options.entries.map((e) => '${e.key}=${e.value}').join(',')}';
  Json toJson() => {
    'tool': tool.name,
    'color': color,
    'width': width,
    'favorite': favorite,
    if (options.isNotEmpty) 'options': options,
  };
  factory ToolPreset.fromJson(Json j) => ToolPreset(
    InkTool.values.byName(j['tool']),
    j['color'],
    number(j['width'], 2),
    favorite: j['favorite'] ?? false,
    options: Map<String, dynamic>.from(j['options'] as Map? ?? const {}),
  );
}

class FigureWindow {
  String id;
  List<String> assets;
  int selected;
  double x, y, width, height;
  bool minimized;
  FigureWindow({
    String? id,
    required this.assets,
    this.selected = 0,
    this.x = 120,
    this.y = 120,
    this.width = 300,
    this.height = 240,
    this.minimized = false,
  }) : id = id ?? newId();
  Json toJson() => {
    'id': id,
    'assets': assets,
    'selected': selected,
    'x': x,
    'y': y,
    'w': width,
    'h': height,
    'min': minimized,
  };
  factory FigureWindow.fromJson(Json j) => FigureWindow(
    id: j['id'],
    assets: List<String>.from(j['assets']),
    selected: j['selected'] ?? 0,
    x: number(j['x'], 120),
    y: number(j['y'], 120),
    width: number(j['w'], 300),
    height: number(j['h'], 240),
    minimized: j['min'] ?? false,
  );
}

class WorkspaceData {
  List<WorkspaceNode> nodes;
  Map<String, NoteDocument> documents;
  Json session, settings;
  List<FigureWindow> figures;
  WorkspaceData({
    List<WorkspaceNode>? nodes,
    Map<String, NoteDocument>? documents,
    Json? session,
    Json? settings,
    List<FigureWindow>? figures,
  }) : nodes = nodes ?? [],
       documents = documents ?? {},
       session = session ?? {},
       settings = settings ?? {},
       figures = figures ?? [];
  Json toJson() => {
    'schema': 1,
    'nodes': nodes.map((v) => v.toJson()).toList(),
    'documents': documents.map((k, v) => MapEntry(k, v.toJson())),
    'session': session,
    'settings': settings,
    'figures': figures.map((v) => v.toJson()).toList(),
  };
  factory WorkspaceData.fromJson(Json j) {
    if (j['schema'] != 1) throw const FormatException('지원하지 않는 Align 형식입니다.');
    final d = WorkspaceData(
      nodes: (j['nodes'] as List)
          .map((v) => WorkspaceNode.fromJson(Map<String, dynamic>.from(v)))
          .toList(),
      documents: (j['documents'] as Map).map(
        (k, v) => MapEntry(
          k.toString(),
          NoteDocument.fromJson(Map<String, dynamic>.from(v)),
        ),
      ),
      session: Map<String, dynamic>.from(j['session'] ?? {}),
      settings: Map<String, dynamic>.from(j['settings'] ?? {}),
      figures: (j['figures'] as List? ?? [])
          .map((v) => FigureWindow.fromJson(Map<String, dynamic>.from(v)))
          .toList(),
    );
    d.validate();
    return d;
  }
  void validate() {
    final ids = nodes.map((n) => n.id).toSet();
    if (ids.length != nodes.length) throw const FormatException('중복 항목 ID');
    final byId = {for (final n in nodes) n.id: n};
    final completed = <String>{};
    for (final n in nodes) {
      if (!n.x.isFinite ||
          !n.y.isFinite ||
          !n.size.isFinite ||
          n.size <= 0 ||
          !n.rotation.isFinite)
        throw const FormatException('잘못된 폴더 좌표');
      if (n.parentId != null &&
          (byId[n.parentId] == null || !byId[n.parentId]!.isFolder))
        throw const FormatException('잘못된 상위 폴더');
      if (n.documentId != null && !documents.containsKey(n.documentId))
        throw const FormatException('문서 누락');
      final seen = <String>{};
      String? p = n.id;
      while (p != null && !completed.contains(p)) {
        if (!seen.add(p)) throw const FormatException('폴더 순환');
        p = byId[p]?.parentId;
      }
      completed.addAll(seen);
    }
    for (final d in documents.values) {
      if (d.pages.isEmpty) throw const FormatException('빈 문서');
      if (d.pages.map((p) => p.id).toSet().length != d.pages.length)
        throw const FormatException('중복 페이지 ID');
      for (final p in d.pages) {
        if (!p.width.isFinite ||
            !p.height.isFinite ||
            p.width <= 0 ||
            p.height <= 0)
          throw const FormatException('잘못된 용지');
        for (final o in p.objects)
          if (!o.x.isFinite ||
              !o.y.isFinite ||
              !o.width.isFinite ||
              !o.height.isFinite ||
              o.width <= 0 ||
              o.height <= 0 ||
              !o.rotation.isFinite)
            throw const FormatException('잘못된 객체 좌표');
        for (final s in p.strokes) {
          if (!s.width.isFinite ||
              s.width <= 0 ||
              s.points.any(
                (p) => !p.x.isFinite || !p.y.isFinite || !p.p.isFinite,
              ))
            throw const FormatException('잘못된 필기 좌표');
        }
      }
    }
  }
}
