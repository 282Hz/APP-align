import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../../app/theme.dart';
import '../../core/ids.dart';
import '../../core/document_text.dart';
import '../../core/document_layout.dart';
import '../../core/ink_engine.dart';
import '../../models/workspace.dart';
import '../../services/pdf_service.dart';
import '../../services/workspace_controller.dart';
import '../../widgets/panels.dart';
import 'equation_editor.dart';

const drawingTools = {
  InkTool.pen,
  InkTool.fountain,
  InkTool.pencil,
  InkTool.brush,
  InkTool.crayon,
  InkTool.highlighter,
  InkTool.underline,
};

class PageSurface extends StatefulWidget {
  final WorkspaceController controller;
  final PdfService? pdf;
  final String documentId, pageId;
  final bool thumbnail, presenting, readOnly;
  final int effectStep;
  final VoidCallback? onWriting;
  const PageSurface({
    super.key,
    required this.controller,
    required this.documentId,
    required this.pageId,
    this.pdf,
    this.thumbnail = false,
    this.presenting = false,
    this.readOnly = false,
    this.effectStep = 999,
    this.onWriting,
  });
  @override
  State<PageSurface> createState() => PageSurfaceState();
}

class PageSurfaceState extends State<PageSurface>
    with TickerProviderStateMixin {
  WorkspaceController get c => widget.controller;
  NotePage get page => c.data.documents[widget.documentId]!.pages.firstWhere(
    (p) => p.id == widget.pageId,
  );
  final live = ValueNotifier<int>(0);
  late AnimationController effectAnimation, laserFade;
  int transitionIndex = -1;
  bool transitionForward = true;
  @override
  void initState() {
    super.initState();
    _inlineFocus.addListener(_inlineFocusChanged);
    _inlineText.addListener(_bodyTyping);
    effectAnimation =
        AnimationController(
            vsync: this,
            duration: const Duration(milliseconds: 300),
          )
          ..value = 1
          ..addListener(() {
            live.value++;
          });
    laserFade =
        AnimationController(
            vsync: this,
            duration: const Duration(milliseconds: 500),
          )
          ..value = 1
          ..addListener(() {
            live.value++;
          });
  }

  @override
  void didUpdateWidget(covariant PageSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.effectStep != widget.effectStep) {
      transitionForward = widget.effectStep > oldWidget.effectStep;
      transitionIndex = transitionForward
          ? oldWidget.effectStep
          : widget.effectStep;
      final effect = page.effects.elementAtOrNull(transitionIndex);
      effectAnimation.duration = Duration(
        milliseconds: effect?.milliseconds ?? 300,
      );
      effectAnimation.forward(from: 0);
    }
  }

  List<InkPoint> points = [];
  late final selected = widget.thumbnail || widget.presenting || widget.readOnly
      ? <String>{}
      : c.selectionFor(widget.documentId, widget.pageId);
  final _inlineText = DocumentTextController();
  final _inlineFocus = FocusNode();
  final _inlineKey = GlobalKey();
  PageObject? _inlineObject;
  bool _inlineNew = false;
  InkStroke? draft;
  int? pointer;
  int? _handlingPointer, _memoHandlePointer;
  final _controlPointers = <int>{};
  void _controlDown(PointerDownEvent event) {
    _handlingPointer = event.pointer;
    _controlPointers.add(event.pointer);
    c.manipulatingPointers.add(event.pointer);
  }

  void _controlEnd(PointerEvent event) {
    _controlPointers.remove(event.pointer);
    c.manipulatingPointers.remove(event.pointer);
    if (_handlingPointer == event.pointer) _handlingPointer = null;
  }

  bool _touchShape = false;
  final _shapeDraft = <PageObject>[];
  double _nextStamp = 0;
  bool get _stampShape => c.shape != 'line' && c.shape != 'arrow';
  int? laserPointer;
  Offset? start, last;
  List<Offset> guides = [];
  double scale = 1;
  bool erasing = false;
  InkTool? eraseRestore;
  Future<List<TextHit>>? _text;
  String? _sourceKey;
  Future<dynamic>? _image;
  final laser = <List<Offset>>[];
  Timer? _textTap, _bodyTimer;
  String _lastBodyText = '';
  bool _flowing = false;
  bool _freeLine = false;
  bool get _navigating => c.navigatingDocuments.contains(widget.documentId);
  Timer? laserTimer, holdTimer;
  PageObject? heldShape;
  Offset? holdAnchor;
  bool heldHighlight = false;
  @override
  void dispose() {
    _releaseInlineEditor();
    c.manipulatingPointers.removeAll(_controlPointers);
    _inlineFocus.removeListener(_inlineFocusChanged);
    _inlineFocus.dispose();
    _inlineText.removeListener(_bodyTyping);
    _bodyTimer?.cancel();
    _inlineText.dispose();
    effectAnimation.dispose();
    laserFade.dispose();
    live.dispose();
    laserTimer?.cancel();
    holdTimer?.cancel();
    _textTap?.cancel();
    super.dispose();
  }

  Offset local(Offset p) => p / scale;
  bool accepts(PointerEvent event) {
    if (widget.thumbnail || widget.presenting || widget.readOnly || c.locked)
      return false;
    final stylus =
        event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus;
    if (event.kind == PointerDeviceKind.mouse) return true;
    return switch (c.settings['inkInput']) {
      'pen' => stylus,
      'touch' => event.kind == PointerDeviceKind.touch,
      _ =>
        stylus ||
            event.kind == PointerDeviceKind.touch &&
                c.settings['palmRejection'] == false,
    };
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final p = page;
      final pending = c.pendingBodyEditor;
      if (pending != null &&
          pending.document == widget.documentId &&
          pending.page == widget.pageId &&
          _inlineObject == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !identical(c.pendingBodyEditor, pending)) return;
          final target = page.objects
              .where((o) => o.id == pending.object)
              .firstOrNull;
          c.pendingBodyEditor = null;
          if (target != null) {
            _beginInline(target);
            _inlineText.selection = TextSelection.collapsed(
              offset: pending.offset.clamp(0, target.text.length),
            );
          }
        });
      }
      scale = box.maxWidth / p.width;
      _inlineText.scale = scale;
      final key =
          '${p.source}:${p.sourcePage}:${p.sourceScale}:${p.sourceX}:${p.sourceY}:${(box.maxWidth * MediaQuery.devicePixelRatioOf(context)).round()}';
      if (_sourceKey != key) {
        _sourceKey = key;
        _image = widget.pdf?.render(
          p,
          width: box.maxWidth * MediaQuery.devicePixelRatioOf(context),
        );
        _text = null;
      }
      return Listener(
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: (event) {
          if (laserPointer == event.pointer) {
            laserPointer = null;
            _fadeLaserAfterIdle();
          }
          _up(event);
          _controlEnd(event);
        },
        onPointerCancel: (event) {
          if (laserPointer == event.pointer) {
            laserPointer = null;
            _fadeLaserAfterIdle();
          }
          _cancel(event);
          _controlEnd(event);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: !widget.thumbnail && !widget.readOnly && !widget.presenting
              ? (details) {
                  if (c.locked || c.laser || _navigating) return;
                  final at = local(details.localPosition);
                  if (c.session['placingMemo'] == true) {
                    _textTap = Timer(kDoubleTapTimeout, () {
                      if (!mounted || _navigating) return;
                      c.session['placingMemo'] = false;
                      final note = PageObject(
                        kind: 'memo',
                        annotation: true,
                        x: at.dx.clamp(0.0, page.width - 160),
                        y: at.dy.clamp(0.0, page.height - 100),
                        width: 160,
                        height: 100,
                        fontSize: 14,
                      );
                      c.mutatePage(
                        (p) => p.objects.add(note),
                        documentId: widget.documentId,
                        pageId: widget.pageId,
                      );
                      _beginInline(note);
                    });
                    return;
                  }
                  final memo = page.objects.reversed
                      .where(
                        (o) =>
                            o.kind == 'memo' &&
                            Rect.fromLTWH(
                              o.x,
                              o.y,
                              o.collapsed ? math.min(120, o.width) : o.width,
                              o.collapsed ? 32 : o.height,
                            ).contains(at),
                      )
                      .firstOrNull;
                  if (memo != null) {
                    if (at.dx >
                            memo.x +
                                (memo.collapsed
                                    ? math.min(120, memo.width)
                                    : memo.width) -
                                32 &&
                        at.dy < memo.y + 32) {
                      c.mutatePage(
                        (_) => memo.collapsed = !memo.collapsed,
                        documentId: widget.documentId,
                        pageId: widget.pageId,
                      );
                    } else if (!memo.collapsed) {
                      _textTap = Timer(kDoubleTapTimeout, () {
                        if (mounted && !_navigating) _beginInline(memo);
                      });
                    }
                    return;
                  }
                  if (c.tool == InkTool.text) {
                    _textTap = Timer(kDoubleTapTimeout, () {
                      if (mounted && !_navigating && c.tool == InkTool.text)
                        _newText(at);
                    });
                    return;
                  }
                  if (!_touchShape || c.tool != InkTool.shape) return;
                  c.activate(widget.documentId);
                  final index = c.data.documents[widget.documentId]!.pages
                      .indexWhere((p) => p.id == widget.pageId);
                  c.setPage(index, widget.documentId);
                  if (_stampShape) {
                    _shapeDraft.add(_stampAt(at));
                    _commitStamps();
                  } else {
                    _placeShape(at, at);
                  }
                  live.value++;
                  c.changed();
                }
              : null,
          onLongPressStart:
              widget.thumbnail || widget.presenting || widget.readOnly
              ? null
              : (d) {
                  if (draft == null && _shapeDraft.isEmpty)
                    _longPress(local(d.localPosition));
                },
          child: RepaintBoundary(
            child: ColoredBox(
              color: Color(p.paperColor),
              child: Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  if (p.source != null && _image != null)
                    Positioned(
                      left: p.sourceX * scale,
                      top: p.sourceY * scale,
                      width: p.sourceWidth * p.sourceScale * scale,
                      height: p.sourceHeight * p.sourceScale * scale,
                      child: FutureBuilder<dynamic>(
                        future: _image,
                        builder: (context, snapshot) {
                          if (snapshot.hasError)
                            return const Center(
                              child: Icon(Icons.broken_image_outlined),
                            );
                          if (snapshot.data == null)
                            return const Center(
                              child: SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            );
                          return Image.memory(
                            snapshot.data,
                            fit: BoxFit.fill,
                            gaplessPlayback: true,
                            filterQuality: FilterQuality.high,
                          );
                        },
                      ),
                    ),
                  if (!widget.thumbnail &&
                      !widget.readOnly &&
                      !widget.presenting &&
                      c.tool == InkTool.text)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(painter: TextLayoutPainter(p)),
                      ),
                    ),
                  Positioned.fill(
                    child: CustomPaint(
                      painter: PaperPainter(
                        p,
                        hide: !widget.readOnly && c.hideBackground,
                      ),
                    ),
                  ),
                  if ((widget.thumbnail ||
                              c.hideBackground ||
                              p.background != BackgroundKind.blank
                          ? null
                          : c.gridFor(widget.documentId))
                      case final GridPreset preset)
                    Positioned.fill(
                      child: CustomPaint(
                        painter: GridPainter(preset, pageWidth: p.width),
                      ),
                    ),
                  Positioned.fill(
                    child: ValueListenableBuilder<int>(
                      valueListenable: live,
                      builder: (context, _, child) => CustomPaint(
                        painter: InkPainter(
                          p,
                          c,
                          selected: selected,
                          editingText: _inlineObject?.id,
                          draft: heldShape == null ? draft : null,
                          heldShape: heldShape,
                          shapeDraft: _shapeDraft,
                          selection: points.map((p) => p.offset).toList(),
                          scale: scale,
                          guides: guides,
                          effectStep: widget.effectStep,
                          presenting: widget.presenting,
                          readOnly: widget.readOnly,
                          transitionIndex: transitionIndex,
                          progress: effectAnimation.value,
                          transitionForward: transitionForward,
                        ),
                      ),
                    ),
                  ),
                  for (final o in p.objects.where(
                    (o) =>
                        o.hasRasterAppearance &&
                        (widget.readOnly ||
                            !c.hideInk ||
                            !o.annotation && o.sourceRect == null),
                  ))
                    AnimatedBuilder(
                      animation: effectAnimation,
                      builder: (context, _) {
                        final style = widget.presenting
                            ? objectAnimation(
                                o,
                                p,
                                widget.effectStep,
                                transitionIndex,
                                effectAnimation.value,
                                transitionForward,
                              )
                            : (true, 1.0, 0.0);
                        return Positioned(
                          left: (o.x + style.$3) * scale,
                          top: o.y * scale,
                          width: o.width * scale,
                          height: o.height * scale,
                          child: IgnorePointer(
                            child: Opacity(
                              opacity: style.$1 ? style.$2 : 0,
                              child: Transform.rotate(
                                angle: o.rotation,
                                child: widget.pdf == null
                                    ? const SizedBox.shrink()
                                    : Image.file(
                                        widget.pdf!.asset(o.asset!),
                                        fit: BoxFit.fill,
                                        filterQuality: FilterQuality.medium,
                                      ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  if (!widget.thumbnail &&
                      !widget.readOnly &&
                      !widget.presenting &&
                      !c.locked)
                    for (final memo in p.objects.where((o) => o.kind == 'memo'))
                      ..._memoControls(memo),
                  if (_inlineObject case final editing?)
                    Positioned(
                      key: _inlineKey,
                      left:
                          (editing.x + (editing.kind == 'memo' ? 8 : 0)) *
                          scale,
                      top:
                          (editing.y + (editing.kind == 'memo' ? 8 : 0)) *
                          scale,
                      width:
                          (editing.width - (editing.kind == 'memo' ? 16 : 0)) *
                          scale,
                      child: TextField(
                        focusNode: _inlineFocus,
                        controller: _inlineText,
                        minLines: 1,
                        maxLines: null,
                        keyboardType: TextInputType.multiline,
                        textAlign: documentTextAlign(
                          _inlineText.base['textAlign'] as String? ?? 'left',
                        ),
                        style: TextStyle(
                          fontFamily: _inlineText.base['fontFamily'] as String?,
                          fontFamilyFallback: const [
                            'Malgun Gothic',
                            'Noto Sans CJK KR',
                          ],
                          color: Color(
                            _inlineText.base['textColor'] as int? ??
                                editing.color,
                          ),
                          backgroundColor:
                              switch (_inlineText.base['textBackground']) {
                                final int color => Color(color),
                                _ => null,
                              },
                          fontSize:
                              number(
                                _inlineText.base['textSize'],
                                editing.fontSize,
                              ) *
                              scale,
                          height: number(
                            _inlineText.base['textLineHeight'],
                            editing.lineHeight,
                          ),
                          fontWeight: _inlineText.base['textBold'] == true
                              ? FontWeight.bold
                              : FontWeight.normal,
                          fontStyle: _inlineText.base['textItalic'] == true
                              ? FontStyle.italic
                              : FontStyle.normal,
                          decoration: TextDecoration.combine([
                            if (_inlineText.base['textUnderline'] == true)
                              TextDecoration.underline,
                            if (_inlineText.base['textStrike'] == true)
                              TextDecoration.lineThrough,
                          ]),
                        ),
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          isCollapsed: true,
                          contentPadding: EdgeInsets.zero,
                          filled: false,
                        ),
                        onTapOutside: (_) {
                          if (!c.inlineFormatting) _inlineFocus.unfocus();
                        },
                      ),
                    ),
                  if (!widget.thumbnail &&
                      !widget.readOnly &&
                      !widget.presenting &&
                      !c.locked)
                    Positioned.fill(
                      child: ValueListenableBuilder<int>(
                        valueListenable: live,
                        builder: (context, _, _) {
                          final tool = c.toolGroup(c.tool);
                          final object =
                              selected.length == 1 &&
                                  (tool == InkTool.shape ||
                                      tool == InkTool.lasso)
                              ? p.objects
                                    .where(
                                      (o) =>
                                          o.id == selected.single &&
                                          o.kind == 'shape',
                                    )
                                    .firstOrNull
                              : null;
                          return object == null
                              ? const SizedBox.shrink()
                              : _shapeHandles(object);
                        },
                      ),
                    ),
                  if (!widget.thumbnail && !widget.readOnly)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: ValueListenableBuilder<int>(
                          valueListenable: live,
                          builder: (context, _, child) => CustomPaint(
                            painter: LaserPainter(
                              [
                                for (final stroke in laser)
                                  List<Offset>.of(stroke),
                              ],
                              scale,
                              laserFade.value,
                              c.settings['laserStyle'] ?? 'tail',
                              color: Color(
                                c.settings['laserColor'] ?? 0xffff312b,
                              ),
                              sizeMultiplier:
                                  [
                                    .65,
                                    1.0,
                                    1.55,
                                  ][((c.settings['laserSize'] as int?) ?? 1)
                                      .clamp(0, 2)],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
  void _showLaser(Offset p) {
    laserTimer?.cancel();
    laserFade.stop();
    laserFade.value = 1;
    if (laser.isEmpty) laser.add([]);
    laser.last.add(p);
    live.value++;
  }

  void _fadeLaserAfterIdle() {
    laserTimer?.cancel();
    laserTimer = Timer(const Duration(milliseconds: 1500), () {
      if (!mounted || laserPointer != null) return;
      laserFade.reverseDuration = const Duration(milliseconds: 800);
      laserFade.reverse(from: 1).whenCompleteOrCancel(() {
        if (mounted && laserFade.value == 0) {
          laser.clear();
          live.value++;
        }
      });
    });
  }

  void _down(PointerDownEvent e) {
    _textTap?.cancel();
    if (_inlineObject != null) {
      final field = _inlineKey.currentContext?.findRenderObject();
      if (field is RenderBox &&
          field.hasSize &&
          (field.localToGlobal(Offset.zero) & field.size).contains(
            e.position,
          )) {
        _controlDown(e);
        return;
      }
    }
    if (widget.thumbnail ||
        widget.readOnly ||
        _handlingPointer == e.pointer ||
        _navigating)
      return;
    _touchShape =
        pointer == null && e.kind == PointerDeviceKind.touch && !accepts(e);
    if (c.laser) {
      if (c.settings['inkInput'] == 'pen' && e.kind == PointerDeviceKind.touch)
        return;
      if (laserPointer == null) {
        laserPointer = e.pointer;
        laser.add([]);
        _showLaser(local(e.localPosition));
      }
      return;
    }
    if (_inlineObject != null || !accepts(e) || c.tool == InkTool.hand) return;
    if (pointer != null) {
      _cancel(e);
      return;
    }
    pointer = e.pointer;
    _freeLine = false;
    start = last = local(e.localPosition);
    c.activate(widget.documentId);
    widget.onWriting?.call();
    final index = c.data.documents[widget.documentId]!.pages.indexWhere(
      (p) => p.id == widget.pageId,
    );
    c.setPage(index, widget.documentId);
    final tool = e.kind == PointerDeviceKind.invertedStylus
        ? InkTool.eraser
        : c.tool;
    if (drawingTools.contains(tool)) {
      points = [_point(e)];
      draft = InkStroke(
        tool: tool,
        color: c.color,
        width: c.width,
        points: points,
        opacity: tool == InkTool.highlighter
            ? (c.settings['highlightOpacity'] as num?)?.toDouble() ?? .4
            : .34,
        pressure: WorkspaceController.penTools.contains(tool)
            ? (e.pressureMax > e.pressureMin &&
                      e.kind == PointerDeviceKind.stylus
                  ? c.settings['penPressure'] as int? ??
                        (tool == InkTool.pen ? 0 : 2)
                  : 0)
            : null,
      );
      live.value++;
    } else if (tool == InkTool.eraser) {
      eraseRestore =
          c.settings['returnToPen'] == true && c.tool == InkTool.eraser
          ? c.toolBeforeEraser
          : null;
      c.checkpoint(widget.documentId);
      erasing = true;
      _erase(start!);
    } else if (tool == InkTool.shape && _stampShape) {
      _shapeDraft.add(_stampAt(start!));
      _nextStamp = math.max(5, _shapeDraft.first.width * 1.15);
      live.value++;
    } else if (tool == InkTool.text) {
      pointer = null;
    } else if (tool == InkTool.lasso || tool == InkTool.rectangleSelect) {
      final hit = page.objects.reversed
          .where(
            (object) =>
                object.kind != 'mask' &&
                (!c.hideInk || !object.annotation) &&
                InkPainter.objectSelectionPath(object).contains(start!),
          )
          .firstOrNull;
      final stroke = c.hideInk
          ? null
          : page.strokes.reversed
                .where(
                  (stroke) =>
                      stroke.bounds
                          .inflate(stroke.width * 1.5 + 5)
                          .contains(start!) &&
                      InkPainter.strokeSelectionPath(stroke).contains(start!),
                )
                .firstOrNull;
      if (hit != null) {
        if (!selected.contains(hit.id)) {
          selected.clear();
          selected.add(hit.id);
          if (hit.groupId != null)
            selected.addAll(
              page.objects
                  .where((o) => o.groupId == hit.groupId)
                  .map((o) => o.id),
            );
        }
        c.checkpoint(widget.documentId);
      } else if (stroke != null) {
        if (!selected.contains(stroke.id)) {
          selected.clear();
          selected.add(stroke.id);
          if (stroke.groupId != null) {
            selected.addAll(
              page.strokes
                  .where((s) => s.groupId == stroke.groupId)
                  .map((s) => s.id),
            );
            selected.addAll(
              page.objects
                  .where((o) => o.groupId == stroke.groupId)
                  .map((o) => o.id),
            );
          }
        }
        c.checkpoint(widget.documentId);
      } else {
        selected.clear();
        points = [_point(e)];
      }
      live.value++;
    } else {
      points = [_point(e)];
      live.value++;
    }
  }

  InkPoint _point(PointerEvent e) {
    final p = local(e.localPosition);
    final pressure = e.pressureMax > e.pressureMin
        ? (e.pressure - e.pressureMin) / (e.pressureMax - e.pressureMin)
        : .5;
    return InkPoint(
      p.dx,
      p.dy,
      pressure.clamp(.05, 1),
      e.timeStamp.inMilliseconds,
      e.tilt,
    );
  }

  void _move(PointerMoveEvent e) {
    if (_navigating) {
      laserPointer = null;
      laser.clear();
      _reset();
      live.value++;
      return;
    }
    if (_textTap != null && e.delta.distance > 0) _textTap?.cancel();
    if (c.laser && !widget.thumbnail && !widget.readOnly) {
      if (laserPointer == e.pointer) _showLaser(local(e.localPosition));
      return;
    }
    if (pointer != e.pointer) return;
    final p = local(e.localPosition), delta = p - (last ?? p);
    last = p;
    if (erasing) {
      _erase(p);
      return;
    }
    if (draft != null) {
      if (holdAnchor != null) {
        _adjustHeld(p);
      } else if ((points.last.offset - p).distance > .12) {
        points.add(_point(e));
        _scheduleHold(p);
      }
      live.value++;
      return;
    }
    if (c.tool == InkTool.shape && start != null) {
      if (_shapeDraft.isNotEmpty) {
        _addShapeStamps(p - delta, p);
      } else {
        heldShape = (p - start!).distance * scale >= 5
            ? _shapeObject(start!, p)
            : null;
        holdTimer?.cancel();
        holdTimer = Timer(const Duration(milliseconds: 650), () {
          if (mounted && pointer != null) {
            _freeLine = true;
            heldShape = _shapeObject(start!, p);
            live.value++;
          }
        });
      }
      live.value++;
      return;
    }
    if (selected.isNotEmpty &&
        (c.tool == InkTool.lasso || c.tool == InkTool.rectangleSelect)) {
      final objects = page.objects
          .where((o) => selected.contains(o.id))
          .toList();
      var move = delta;
      if (objects.isNotEmpty) {
        final bounds = objects
            .map((o) => o.rect)
            .reduce((a, b) => a.expandToInclude(b));
        final snap = InkEngine.snap(
          bounds.shift(delta),
          page.objects
              .where((o) => !selected.contains(o.id))
              .map((o) => o.rect)
              .toList(),
          Size(page.width, page.height),
        );
        move += snap.$1;
        guides = snap.$2;
      }
      for (final o in objects) {
        o.x += move.dx;
        o.y += move.dy;
      }
      for (final s in page.strokes.where((s) => selected.contains(s.id))) {
        s.points = s.points
            .map(
              (p) => InkPoint(p.x + move.dx, p.y + move.dy, p.p, p.t, p.tilt),
            )
            .toList();
      }
      live.value++;
      return;
    }
    points.add(_point(e));
    live.value++;
  }

  void _scheduleHold(Offset point) {
    holdTimer?.cancel();
    holdTimer = Timer(const Duration(milliseconds: 2500), () {
      final stroke = draft;
      if (stroke == null || !mounted || c.locked || points.length < 3) return;
      if (stroke.tool == InkTool.highlighter) {
        if ((points.first.offset - point).distance < 12) return;
        heldHighlight = true;
      } else if (WorkspaceController.penTools.contains(stroke.tool)) {
        heldShape = InkEngine.heldShape(stroke);
        if (heldShape == null) return;
      } else {
        return;
      }
      holdAnchor = point;
      _adjustHeld(point);
      live.value++;
    });
  }

  void _adjustHeld(Offset point) {
    final stroke = draft!;
    if (heldHighlight) {
      stroke.points = [
        points.first,
        InkPoint(point.dx, point.dy, .5, points.last.t),
      ];
      return;
    }
    final shape = heldShape!;
    if (shape.shape == 'line' || shape.shape == 'arrow') {
      if ((point - holdAnchor!).distanceSquared <= 1) return;
      heldShape = InkEngine.shapeFromVertices(stroke, shape.shape, [
        points.first.offset,
        point,
      ]);
      return;
    }
    final previous = holdAnchor!;
    final delta = point - previous;
    shape.width = (shape.width + delta.dx).clamp(1, page.width * 2);
    shape.height = (shape.height + delta.dy).clamp(1, page.height * 2);
    holdAnchor = point;
  }

  void _erase(Offset point) {
    final strokes = page.strokes;
    final whole = c.settings['wholeEraser'] == true;
    if (c.settings['highlightEraser'] == true) {
      page.strokes = [
        for (final stroke in strokes)
          if (stroke.tool == InkTool.highlighter)
            ...InkEngine.erase([stroke], point, c.width * 3 + 5, whole: whole)
          else
            stroke,
      ];
    } else {
      page.strokes = InkEngine.erase(
        strokes,
        point,
        c.width * 3 + 5,
        whole: whole,
      );
    }
    live.value++;
  }

  Future<void> _up(PointerUpEvent e) async {
    if (_navigating) {
      laserPointer = null;
      laser.clear();
      _reset();
      return;
    }
    if (e.pointer != pointer) return;
    pointer = null;
    holdTimer?.cancel();
    if (c.locked) {
      erasing = false;
      _reset();
      return;
    }
    if (draft != null) {
      final stroke = draft!, target = page;
      final corrected = heldShape;
      final straightened = heldHighlight;
      if (!straightened) {
        final smoothing =
            c.settings['inkSmoothing'] as int? ??
            (c.settings['smooth'] == false ? 0 : 2);
        stroke.points = InkEngine.finish(
          points,
          smoothing: smoothing,
          dehook: c.settings.containsKey('inkSmoothing')
              ? smoothing > 0
              : c.settings['dehook'] != false,
        );
      }
      if (corrected != null && !c.locked) {
        c.checkpoint(widget.documentId);
        target.strokes.add(stroke);
        c.checkpoint(widget.documentId);
        target.strokes.removeLast();
        target.objects.add(corrected);
        _reset();
        c.rememberTool();
        return;
      }
      // Release this gesture before OCR/text lookup yields. Its completion must
      // not clear a new pen gesture that started while recognition was pending.
      _reset();
      final highlight =
          stroke.tool == InkTool.highlighter ||
          stroke.tool == InkTool.underline;
      final matchHighlight =
          highlight && !straightened && c.settings['highlightAuto'] != false;
      final matchUnderline =
          WorkspaceController.penTools.contains(stroke.tool) &&
          c.settings['autoUnderline'] == true &&
          _underlineCandidate(stroke);
      if ((matchHighlight || matchUnderline) && stroke.points.length > 1) {
        final hits = await (_text ??= _textHits(target));
        if (!mounted ||
            c.locked ||
            !identical(
              c.data.documents[widget.documentId]?.pages
                  .where((p) => p.id == widget.pageId)
                  .firstOrNull,
              target,
            ))
          return;
        final fitted = _fitText(
          stroke,
          hits,
          underline: matchUnderline || stroke.tool == InkTool.underline,
        );
        if (fitted.isNotEmpty) {
          c.checkpoint(widget.documentId);
          target.strokes.addAll(fitted);
          c.rememberTool();
          c.changed();
          return;
        }
      }
      c.checkpoint(widget.documentId);
      target.strokes.add(stroke);
      c.rememberTool();
      c.changed();
      return;
    } else if (erasing) {
      erasing = false;
      if (eraseRestore != null) c.setTool(eraseRestore!);
      eraseRestore = null;
    } else if ((c.tool == InkTool.lasso || c.tool == InkTool.rectangleSelect) &&
        points.length > 2) {
      final area = Path();
      if (c.tool == InkTool.rectangleSelect) {
        area.addRect(Rect.fromPoints(points.first.offset, points.last.offset));
      } else {
        area.addPolygon([for (final point in points) point.offset], true);
      }
      final partial = c.settings['includePartialSelection'] != false;
      selected.addAll(
        page.objects
            .where(
              (object) =>
                  object.kind != 'mask' &&
                  (!c.hideInk || !object.annotation) &&
                  InkPainter.matchesSelection(
                    area,
                    InkPainter.objectSelectionPath(object),
                    partial: partial,
                  ),
            )
            .map((object) => object.id),
      );
      if (!c.hideInk) {
        selected.addAll(
          page.strokes
              .where(
                (stroke) => InkPainter.matchesSelection(
                  area,
                  InkPainter.strokeSelectionPath(stroke),
                  partial: partial,
                ),
              )
              .map((stroke) => stroke.id),
        );
      }
    } else if (c.tool == InkTool.shape && start != null && last != null) {
      if (_shapeDraft.isNotEmpty) {
        _addShapeStamps(last!, local(e.localPosition));
        _commitStamps();
      } else {
        _placeShape(start!, last!);
      }
    } else if (c.tool == InkTool.figure && start != null && last != null) {
      final r = Rect.fromPoints(
        start!,
        last!,
      ).intersect(Rect.fromLTWH(0, 0, page.width, page.height));
      if (r.width > 8 && r.height > 8) await _figure(r);
    }
    _reset();
    c.changed();
    if (selected.isNotEmpty &&
        mounted &&
        (c.tool == InkTool.lasso || c.tool == InkTool.rectangleSelect))
      _selectionMenu();
  }

  PageObject _stampAt(Offset center) {
    final template = _shapeDraft.firstOrNull;
    if (template != null) {
      return PageObject(
        kind: 'shape',
        annotation: true,
        shape: template.shape,
        x: center.dx - template.width / 2,
        y: center.dy - template.height / 2,
        width: template.width,
        height: template.height,
        rotation: template.rotation,
        lineWidth: template.lineWidth,
        lineStyle: template.lineStyle,
        color: template.color,
        fillColor: template.fillColor,
        fillet: template.fillet,
      );
    }
    final size = number(c.settings['shapeSize'], 56).clamp(5.0, 150.0);
    final aspect = c.shape == 'rectangle' || c.shape == 'ellipse' ? .68 : 1.0;
    final half = Offset(size / 2, size * aspect / 2);
    return _shapeObject(center - half, center + half);
  }

  void _addShapeStamps(Offset from, Offset to) {
    final delta = to - from;
    final distance = delta.distance;
    if (distance < .001) return;
    final spacing = math.max(5, _shapeDraft.first.width * 1.15);
    while (_nextStamp <= distance) {
      final center = from + delta * (_nextStamp / distance);
      if (center.dx >= 0 &&
          center.dx <= page.width &&
          center.dy >= 0 &&
          center.dy <= page.height) {
        _shapeDraft.add(_stampAt(center));
      }
      _nextStamp += spacing;
    }
    _nextStamp -= distance;
  }

  void _commitStamps() {
    if (_shapeDraft.isEmpty || c.locked) return;
    c.checkpoint(widget.documentId);
    page.objects.addAll(_shapeDraft);
    selected
      ..clear()
      ..add(_shapeDraft.last.id);
    _shapeDraft.clear();
    c.rememberTool();
  }

  void _placeShape(Offset from, Offset to) {
    final bounds = Rect.fromPoints(from, to);
    if (bounds.longestSide * scale < 5) {
      final hit = page.objects.reversed
          .where(
            (o) =>
                o.kind == 'shape' && o.rect.inflate(3 / scale).contains(from),
          )
          .firstOrNull;
      if (hit == null || selected.remove(hit.id)) {
        if (hit == null) selected.clear();
      } else {
        selected
          ..clear()
          ..add(hit.id);
      }
      return;
    }
    final object = heldShape ?? _shapeObject(from, to);
    c.checkpoint(widget.documentId);
    page.objects.add(object);
    selected
      ..clear()
      ..add(object.id);
    c.rememberTool();
  }

  PageObject _shapeObject(Offset from, Offset to) {
    if (!_freeLine && (c.shape == 'line' || c.shape == 'arrow')) {
      final delta = to - from;
      final angle =
          (math.atan2(delta.dy, delta.dx) / (math.pi / 4)).round() *
          math.pi /
          4;
      to = from + Offset(math.cos(angle), math.sin(angle)) * delta.distance;
    }
    final bounds = Rect.fromPoints(from, to);
    final regular = const {
      'square',
      'circle',
      'triangle',
      'star',
      'polygon',
      'hexagon',
    }.contains(c.shape);
    final size = regular
        ? Rect.fromLTWH(
            bounds.left,
            bounds.top,
            bounds.longestSide,
            bounds.longestSide,
          )
        : bounds;
    final fill = c.settings['shapeFill'];
    final fillColor = c.settings['shapeFillColor'] as int? ?? c.color;
    final vertices = ['line', 'arrow'].contains(c.shape)
        ? [
            Offset(from.dx <= to.dx ? 0 : 1, from.dy <= to.dy ? 0 : 1),
            Offset(from.dx <= to.dx ? 1 : 0, from.dy <= to.dy ? 1 : 0),
          ]
        : <Offset>[];
    return PageObject(
      kind: 'shape',
      annotation: true,
      shape: c.shape,
      freeAngle: _freeLine,
      x: size.left,
      y: size.top,
      width: math.max(size.width, 1),
      height: math.max(size.height, 1),
      rotation: number(c.settings['shapeRotation']),
      color: c.color,
      lineWidth: c.width.clamp(1.0, 8.0),
      vertices: vertices,
      fillet: _stampShape && c.shape != 'circle' && c.shape != 'ellipse'
          ? number(c.settings['shapeFillet'], 0).clamp(0.0, 75.0)
          : null,
      lineStyle: c.settings['shapeStroke'] as String? ?? 'solid',
      fillColor: fill == 'filled'
          ? fillColor
          : fill == 'light'
          ? Color(fillColor).withValues(alpha: .22).toARGB32()
          : null,
    );
  }

  Widget _shapeHandles(PageObject object) {
    final rotation = object.rotation;
    final center = object.rect.center;
    Offset rotate(Offset delta, double angle) => Offset(
      delta.dx * math.cos(angle) - delta.dy * math.sin(angle),
      delta.dx * math.sin(angle) + delta.dy * math.cos(angle),
    );
    Offset onScreen(Offset at) =>
        (center + rotate(at - center, rotation)) * scale;

    Widget handle(
      Offset point,
      String label,
      IconData icon, {
      required void Function(DragUpdateDetails) move,
      bool circle = false,
      VoidCallback? onHold,
    }) => Positioned(
      left: (point.dx - 16).clamp(0, math.max(0, page.width * scale - 32)),
      top: (point.dy - 16).clamp(0, math.max(0, page.height * scale - 32)),
      width: 32,
      height: 32,
      child: Listener(
        onPointerDown: _controlDown,
        onPointerUp: _controlEnd,
        onPointerCancel: _controlEnd,
        child: Tooltip(
          message: label,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onLongPressStart: onHold == null
                ? null
                : (_) {
                    c.checkpoint(widget.documentId);
                    onHold();
                  },
            onLongPressMoveUpdate: onHold == null
                ? null
                : (e) {
                    move(
                      DragUpdateDetails(
                        delta:
                            e.localOffsetFromOrigin -
                            (holdAnchor ?? Offset.zero),
                        globalPosition: e.globalPosition,
                      ),
                    );
                    holdAnchor = e.localOffsetFromOrigin;
                    live.value++;
                  },
            onLongPressEnd: onHold == null
                ? null
                : (_) {
                    holdAnchor = null;
                    c.changed();
                  },
            onPanStart: (_) => c.checkpoint(widget.documentId),
            onPanUpdate: (event) {
              move(event);
              live.value++;
            },
            onPanEnd: (_) => c.changed(),
            onPanCancel: c.changed,
            child: Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: alignGold,
                  shape: circle ? BoxShape.circle : BoxShape.rectangle,
                  borderRadius: circle ? null : BorderRadius.circular(2),
                  border: Border.all(color: graphite),
                ),
                child: SizedBox.square(
                  dimension: circle ? 15 : 13,
                  child: Icon(icon, color: graphite, size: 10),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final rect = object.rect;
    final corners = [
      rect.topLeft,
      rect.topRight,
      rect.bottomRight,
      rect.bottomLeft,
    ];
    final signs = [
      const Offset(-1, -1),
      const Offset(1, -1),
      const Offset(1, 1),
      const Offset(-1, 1),
    ];
    final line = object.shape == 'line' || object.shape == 'arrow';
    final rectangular = object.shape == 'rectangle' || object.shape == 'square';
    final ellipse = object.shape == 'circle' || object.shape == 'ellipse';
    final vertices = ellipse ? <Offset>[] : InkPainter.shapeVertices(object);
    final visualWidth = math.max(27 / scale, object.width / 2);
    final visualHeight = math.max(27 / scale, object.height / 2);
    final arc = Offset(0, visualHeight + 39 / scale);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (!line)
          for (var i = 0; i < corners.length; i++)
            handle(
              onScreen(
                center +
                    Offset(
                      signs[i].dx * visualWidth,
                      signs[i].dy * visualHeight,
                    ),
              ),
              '도형 크기 ${i + 1}',
              Icons.open_in_full,
              move: (event) {
                final delta = rotate(event.delta / scale, -object.rotation);
                final before = object.rect.center;
                final width = (object.width + delta.dx * signs[i].dx).clamp(
                  3.0,
                  page.width * 2,
                );
                final height = (object.height + delta.dy * signs[i].dy).clamp(
                  3.0,
                  page.height * 2,
                );
                final shift = rotate(
                  Offset(
                    (width - object.width) * signs[i].dx / 2,
                    (height - object.height) * signs[i].dy / 2,
                  ),
                  object.rotation,
                );
                object.width = width;
                object.height = height;
                object.x = before.dx + shift.dx - width / 2;
                object.y = before.dy + shift.dy - height / 2;
              },
            ),
        if (line || !ellipse && !rectangular)
          for (var i = 0; i < vertices.length; i++)
            handle(
              onScreen(rect.topLeft + vertices[i]),
              line ? '선 끝점 ${i + 1}' : '꼭짓점 ${i + 1}',
              Icons.add,
              circle: true,
              onHold: line
                  ? () {
                      object.freeAngle = true;
                      holdAnchor = Offset.zero;
                    }
                  : null,
              move: (event) {
                final points = InkPainter.shapeVertices(object);
                points[i] += rotate(event.delta / scale, -object.rotation);
                if (line && !object.freeAngle) {
                  final other = points[1 - i], delta = points[i] - other;
                  final angle =
                      (math.atan2(delta.dy, delta.dx) / (math.pi / 4)).round() *
                      math.pi /
                      4;
                  points[i] =
                      other +
                      Offset(math.cos(angle), math.sin(angle)) * delta.distance;
                }
                _replaceVertices(object, points);
              },
            ),
        handle(
          onScreen(center - arc),
          '도형 회전',
          Icons.rotate_right,
          circle: true,
          move: (event) {
            final box = context.findRenderObject() as RenderBox;
            final aim =
                box.globalToLocal(event.globalPosition) / scale -
                object.rect.center;
            final angle = math.atan2(aim.dy, aim.dx) + math.pi / 2;
            final snapped = (angle / (math.pi / 4)).round() * math.pi / 4;
            object.rotation = (angle - snapped).abs() < .09 ? snapped : angle;
          },
        ),
      ],
    );
  }

  void _replaceVertices(PageObject object, List<Offset> points) {
    // Rebase local vertices while keeping their original world positions.
    final left = points.map((v) => v.dx).reduce(math.min);
    final top = points.map((v) => v.dy).reduce(math.min);
    final w = math.max(1.0, points.map((v) => v.dx).reduce(math.max) - left);
    final h = math.max(1.0, points.map((v) => v.dy).reduce(math.max) - top);
    final offset = Offset(
      left + w / 2 - object.width / 2,
      top + h / 2 - object.height / 2,
    );
    final center =
        object.rect.center +
        Offset(
          offset.dx * math.cos(object.rotation) -
              offset.dy * math.sin(object.rotation),
          offset.dx * math.sin(object.rotation) +
              offset.dy * math.cos(object.rotation),
        );
    object
      ..x = center.dx - w / 2
      ..y = center.dy - h / 2
      ..width = w
      ..height = h
      ..vertices = [
        for (final point in points)
          Offset((point.dx - left) / w, (point.dy - top) / h),
      ];
  }

  Future<void> _shapeProperties(PageObject object) async {
    final width = TextEditingController(text: object.width.toStringAsFixed(1));
    final height = TextEditingController(
      text: object.height.toStringAsFixed(1),
    );
    final rotation = TextEditingController(
      text: (object.rotation * 180 / math.pi).toStringAsFixed(1),
    );
    final weight = TextEditingController(
      text: object.lineWidth.toStringAsFixed(1),
    );
    var color = object.color;
    var fill = object.fillColor;
    var fillet = object.fillet;
    var stroke = object.lineStyle;
    final accepted = await panel<bool>(
      context,
      '도형 속성',
      (ctx) => StatefulBuilder(
        builder: (context, update) {
          Widget field(String label, TextEditingController input) => Expanded(
            child: TextField(
              controller: input,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              decoration: InputDecoration(labelText: label),
            ),
          );
          return Column(
            children: [
              Row(
                children: [
                  field('너비 (pt)', width),
                  const SizedBox(width: 8),
                  field('높이 (pt)', height),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  field('회전 (°)', rotation),
                  const SizedBox(width: 8),
                  field('선 굵기 (pt)', weight),
                ],
              ),
              if (object.acceptsFillet)
                Row(
                  children: [
                    const Text('전체 필렛'),
                    Expanded(
                      child: Slider(
                        value: (fillet ?? 0).clamp(0.0, 75.0),
                        max: 75,
                        divisions: 75,
                        label: '${(fillet ?? 0).round()} pt',
                        onChanged: (value) => update(() => fillet = value),
                      ),
                    ),
                  ],
                ),
              DropdownButton<String>(
                value: stroke,
                items: const [
                  DropdownMenuItem(value: 'solid', child: Text('실선')),
                  DropdownMenuItem(value: 'dash', child: Text('파선')),
                  DropdownMenuItem(value: 'dot', child: Text('점선')),
                ],
                onChanged: (value) {
                  if (value != null) update(() => stroke = value);
                },
              ),
              Wrap(
                children: [
                  TextButton(
                    onPressed: () async {
                      final chosen = await colorPanel(
                        context,
                        c,
                        initial: color,
                      );
                      if (context.mounted && chosen != null)
                        update(() => color = chosen);
                    },
                    child: const Text('선색'),
                  ),
                  TextButton(
                    onPressed: () async {
                      final chosen = await colorPanel(
                        context,
                        c,
                        initial: fill ?? color,
                      );
                      if (context.mounted && chosen != null)
                        update(() => fill = chosen);
                    },
                    child: const Text('채움색'),
                  ),
                  TextButton(
                    onPressed: fill == null
                        ? null
                        : () => update(() => fill = null),
                    child: const Text('채움 없음'),
                  ),
                ],
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('적용'),
              ),
            ],
          );
        },
      ),
    );
    if (mounted && accepted == true) {
      double numeric(
        TextEditingController controller,
        double current,
        double min,
        double max,
      ) {
        final result = double.tryParse(controller.text);
        return result == null || !result.isFinite
            ? current
            : result.clamp(min, max);
      }

      c.mutatePage(
        (page) {
          final target = page.objects
              .where((o) => o.id == object.id)
              .firstOrNull;
          if (target == null) return;
          target.width = numeric(width, target.width, 1, page.width * 2);
          target.height = numeric(height, target.height, 1, page.height * 2);
          target.rotation =
              numeric(rotation, target.rotation * 180 / math.pi, -360, 360) *
              math.pi /
              180;
          target.lineWidth = numeric(weight, target.lineWidth, .1, 72);
          target.color = color;
          target.fillColor = fill;
          target.fillet = fillet;
          target.lineStyle = stroke;
        },
        documentId: widget.documentId,
        pageId: widget.pageId,
      );
    }
    Future<void>.delayed(const Duration(milliseconds: 400), () {
      for (final input in [width, height, rotation, weight]) {
        input.dispose();
      }
    });
  }

  bool _underlineCandidate(InkStroke stroke) {
    if (stroke.points.length < 3) return false;
    final dx = (stroke.points.last.x - stroke.points.first.x).abs();
    final y = stroke.points.map((point) => point.y);
    return dx >= 12 &&
        (y.reduce(math.max) - y.reduce(math.min)) <= math.min(7, dx * .18);
  }

  Future<List<TextHit>> _textHits(NotePage target) async {
    final pdf = widget.pdf;
    final hits = pdf == null
        ? <TextHit>[]
        : await pdf.text(target).catchError((Object _) => <TextHit>[]);
    return [
      ...hits,
      for (final object in target.objects.where(
        (o) => o.kind == 'text' && o.text.isNotEmpty && o.rotation.abs() < .02,
      ))
        for (final entry in object.text.split('\n').indexed)
          if (entry.$2.trim().isNotEmpty)
            TextHit(
              entry.$2,
              Rect.fromLTWH(
                object.x,
                object.y + entry.$1 * object.fontSize * object.lineHeight,
                math.min(object.width, entry.$2.length * object.fontSize * .55),
                object.fontSize * object.lineHeight,
              ),
            ),
    ];
  }

  List<InkStroke> _fitText(
    InkStroke stroke,
    List<TextHit> hits, {
    required bool underline,
  }) {
    final bounds = stroke.bounds;
    final matched = <InkStroke>[];
    for (final hit in hits) {
      final left = math.max(hit.rect.left, bounds.left);
      final right = math.min(hit.rect.right, bounds.right);
      if (right - left < math.min(6, hit.rect.width * .4)) continue;
      final targetY = underline ? hit.rect.bottom : hit.rect.center.dy;
      final tolerance = underline
          ? (hit.rect.height * .3).clamp(2, 6)
          : hit.rect.height * .55;
      if ((bounds.center.dy - targetY).abs() > tolerance ||
          right - left < math.min(bounds.width * .25, hit.rect.width * .25))
        continue;
      final width = underline ? stroke.width : hit.rect.height;
      final y = targetY;
      matched.add(
        InkStroke(
          tool: underline ? InkTool.underline : stroke.tool,
          color: stroke.color,
          width: width,
          opacity: stroke.opacity,
          points: [InkPoint(left, y, .5, 0), InkPoint(right, y, .5, 1)],
        ),
      );
    }
    return matched;
  }

  void _cancel(PointerEvent e) {
    // Android can cancel a palm/finger pointer while the pen is still down.
    if (e.pointer != pointer) return;
    pointer = null;
    erasing = false;
    _reset();
    c.changed();
  }

  void _reset() {
    holdTimer?.cancel();
    points = [];
    draft = null;
    start = null;
    last = null;
    guides = [];
    heldShape = null;
    heldHighlight = false;
    holdAnchor = null;
    _shapeDraft.clear();
    _nextStamp = 0;
    live.value++;
  }

  Future<void> _editEquation(PageObject object) async {
    final store = widget.pdf?.store;
    if (store == null || c.locked) return;
    final originalPage = page;
    final result = await editEquation(
      context,
      source: object.text,
      leftHand: c.leftHand,
      paper: Color(originalPage.paperColor),
      ink: Color(object.color),
    );
    if (!mounted || result == null || c.locked || result.source == object.text)
      return;
    try {
      final asset = await store.putBlob(result.png);
      if (!mounted ||
          c.locked ||
          c.data.documents[widget.documentId]?.pages.contains(originalPage) !=
              true ||
          !originalPage.objects.contains(object))
        return;
      final scale = math.min(
        object.fontSize / equationFontSize,
        math.min(
          originalPage.width * .95 / result.size.width,
          originalPage.height * .95 / result.size.height,
        ),
      );
      final width = result.size.width * scale;
      final height = result.size.height * scale;
      c.mutatePage(
        (_) {
          object
            ..text = result.source
            ..asset = asset
            ..fontSize = equationFontSize * scale
            ..width = width
            ..height = height
            ..x = object.x.clamp(0.0, originalPage.width - width).toDouble()
            ..y = object.y.clamp(0.0, originalPage.height - height).toDouble();
        },
        documentId: widget.documentId,
        pageId: widget.pageId,
      );
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('수식을 저장하지 못했어요. 다시 시도해 주세요.')),
        );
    }
  }

  List<Widget> _memoControls(PageObject memo) {
    final width = memo.collapsed ? math.min(120.0, memo.width) : memo.width;
    final widgets = <Widget>[
      Positioned(
        left: (memo.x + width) * scale - 32,
        top: memo.y * scale,
        width: 32,
        height: 32,
        child: Listener(
          onPointerDown: _controlDown,
          onPointerUp: _controlEnd,
          onPointerCancel: _controlEnd,
          child: Tooltip(
            message: memo.collapsed ? '메모 펼치기' : '메모 접기',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                c.commitInlineText?.call();
                c.mutatePage(
                  (_) => memo.collapsed = !memo.collapsed,
                  documentId: widget.documentId,
                  pageId: widget.pageId,
                );
              },
              child: Align(
                alignment: Alignment.topRight,
                child: Icon(
                  memo.collapsed ? Icons.unfold_more : Icons.unfold_less,
                  size: 18,
                  color: graphite,
                ),
              ),
            ),
          ),
        ),
      ),
    ];
    if (!selected.contains(memo.id) || memo.collapsed || _inlineObject != null)
      return widgets;
    Widget handle(
      double x,
      double y,
      String label,
      void Function(Offset) update,
    ) => Positioned(
      left: x * scale - 16,
      top: y * scale - 16,
      width: 32,
      height: 32,
      child: Listener(
        onPointerDown: (event) {
          if (_memoHandlePointer != null) return;
          _memoHandlePointer = event.pointer;
          _controlDown(event);
          c.checkpoint(widget.documentId);
        },
        onPointerMove: (event) {
          if (_memoHandlePointer != event.pointer) return;
          update(event.localDelta / scale);
          live.value++;
          setState(() {});
        },
        onPointerUp: (event) {
          if (_memoHandlePointer == event.pointer) {
            _memoHandlePointer = null;
            c.changed();
          }
          _controlEnd(event);
        },
        onPointerCancel: (event) {
          _memoHandlePointer = null;
          _controlEnd(event);
          c.changed();
        },
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: {
            EagerGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                  EagerGestureRecognizer.new,
                  (_) {},
                ),
          },
          child: Tooltip(
            message: label,
            child: Center(
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: alignGold,
                  border: Border.all(color: graphite),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    widgets.add(
      handle(memo.x + memo.width / 2, memo.y, '메모 이동', (d) {
        memo.x = (memo.x + d.dx).clamp(0, page.width - memo.width);
        memo.y = (memo.y + d.dy).clamp(0, page.height - memo.height);
      }),
    );
    widgets.add(
      handle(memo.x + memo.width, memo.y + memo.height, '메모 크기 조절', (d) {
        memo.width = (memo.width + d.dx).clamp(64, page.width - memo.x);
        memo.height = (memo.height + d.dy).clamp(48, page.height - memo.y);
      }),
    );
    return widgets;
  }

  Future<void> _editText(PageObject object) async {
    _beginInline(object);
  }

  void _beginInline(PageObject object, {bool isNew = false}) {
    if (_inlineObject != null || c.locked) return;
    c.commitInlineText?.call();
    if (object.body) object = PageObject.fromJson(object.toJson());
    _inlineText.load(
      object,
      defaults: isNew ? {...c.settings, ...page.textDefaults} : null,
    );
    c.editingTextObject = object;
    c.inlineText = _inlineText;
    c.commitInlineText = _commitInlineEditor;
    c.focusInlineText = _inlineFocus.requestFocus;
    setState(() {
      _inlineObject = object;
      _inlineNew = isNew;
    });
    _lastBodyText = _inlineText.text;
    _inlineFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final anchor = _inlineKey.currentContext;
      if (mounted && anchor != null)
        Scrollable.ensureVisible(
          anchor,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
    });
    c.changed(save: false);
  }

  void _newText(Offset at) {
    if (_inlineObject != null || c.locked) return;
    final positioned = page.objects.reversed
        .where((o) => o.kind == 'text' && !o.body && o.rect.contains(at))
        .firstOrNull;
    if (positioned != null) {
      _beginInline(positioned);
      return;
    }
    final existing =
        page.objects.where((o) => o.body && o.rect.contains(at)).firstOrNull ??
        page.objects.where((o) => o.body).firstOrNull;
    if (existing != null) {
      _beginInline(existing);
      return;
    }
    final column = textColumns(page).first;
    final object = PageObject(
      body: true,
      groupId: newId(),
      annotation: true,
      x: column.left,
      y: column.top,
      width: column.width,
      height: column.height,
      color: c.color,
    );
    applyObjectTextDefaults(object, {...c.settings, ...page.textDefaults});
    _beginInline(object, isNew: true);
  }

  PageObject _captureBody() {
    final object = PageObject.fromJson(_inlineObject!.toJson())
      ..text = _inlineText.text
      ..textRuns = List.of(_inlineText.runs);
    applyObjectTextDefaults(object, _inlineText.base);
    return object;
  }

  void _bodyTyping() {
    if (_flowing ||
        _inlineObject?.body != true ||
        _lastBodyText == _inlineText.text &&
            _inlineText.value.composing.isValid &&
            !_inlineText.value.composing.isCollapsed)
      return;
    _lastBodyText = _inlineText.text;
    _bodyTimer?.cancel();
    _bodyTimer = Timer(const Duration(milliseconds: 120), () {
      if (!mounted ||
          _inlineObject?.body != true ||
          c.locked ||
          !_inlineText.selection.isCollapsed ||
          _inlineText.selection.extentOffset != _inlineText.text.length ||
          !_inlineText.value.composing.isCollapsed &&
              _inlineText.value.composing.isValid)
        return;
      final source = _captureBody();
      final painter = TextPainter(
        text: documentTextSpan(
          source.text,
          source.textRuns,
          documentTextStyle(source),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: source.width);
      final overflow = painter.height > textColumns(page).first.height + .01;
      painter.dispose();
      if (!overflow) return;
      _flowing = true;
      final doc = c.data.documents[widget.documentId]!;
      var cursor = _inlineText.selection.extentOffset;
      for (final p in doc.pages) {
        var found = false;
        for (final old in p.objects.where(
          (o) => o.body && o.groupId == source.groupId,
        )) {
          if (old.id == source.id) {
            found = true;
            break;
          }
          cursor += old.text.length;
        }
        if (found) break;
      }
      c.mutatePage(
        (p) => reflowBody(doc, p, updatedBody(doc, source)),
        documentId: widget.documentId,
        pageId: widget.pageId,
      );
      NotePage? targetPage;
      PageObject? target;
      for (final p in doc.pages) {
        for (final piece in p.objects.where(
          (o) => o.body && o.groupId == source.groupId,
        )) {
          if (cursor <= piece.text.length) {
            targetPage = p;
            target = piece;
            break;
          }
          cursor -= piece.text.length;
        }
        if (target != null) break;
      }
      if (target != null && targetPage != null) {
        if (targetPage.id == page.id) {
          _inlineObject = PageObject.fromJson(target.toJson());
          _inlineNew = false;
          c.editingTextObject = _inlineObject;
          _inlineText.load(_inlineObject!);
          _inlineText.selection = TextSelection.collapsed(
            offset: cursor.clamp(0, _inlineText.text.length),
          );
          _lastBodyText = _inlineText.text;
          setState(() {});
        } else {
          _releaseInlineEditor();
          setState(() => _inlineObject = null);
          c.pendingBodyEditor = (
            document: widget.documentId,
            page: targetPage.id,
            object: target.id,
            offset: cursor,
          );
          c.setPage(doc.pages.indexOf(targetPage), widget.documentId);
        }
      }
      _flowing = false;
    });
  }

  void _releaseInlineEditor() {
    _bodyTimer?.cancel();
    if (identical(c.inlineText, _inlineText)) {
      c.inlineText = null;
      c.editingTextObject = null;
      c.commitInlineText = null;
      c.focusInlineText = null;
      c.inlineFormatting = false;
    }
  }

  void _inlineFocusChanged() {
    if (!_inlineFocus.hasFocus && !c.inlineFormatting) _commitInlineEditor();
  }

  void _commitInlineEditor() {
    final object = _inlineObject;
    if (!mounted || object == null) return;
    final value = _inlineText.text;
    _releaseInlineEditor();
    setState(() => _inlineObject = null);
    _inlineFocus.unfocus();
    if (c.locked || value.trim().isEmpty && _inlineNew) {
      c.changed(save: false);
      return;
    }
    c.mutatePage(
      (page) {
        object
          ..text = value
          ..textRuns = List.of(_inlineText.runs)
          ..fontSize = number(_inlineText.base['textSize'], object.fontSize)
          ..lineHeight = number(
            _inlineText.base['textLineHeight'],
            object.lineHeight,
          )
          ..fontFamily = _inlineText.base['fontFamily'] as String?
          ..color = _inlineText.base['textColor'] as int? ?? object.color
          ..textBackground = _inlineText.base['textBackground'] as int?
          ..align = _inlineText.base['textAlign'] as String? ?? object.align
          ..bold = _inlineText.base['textBold'] == true
          ..italic = _inlineText.base['textItalic'] == true
          ..underline = _inlineText.base['textUnderline'] == true
          ..strike = _inlineText.base['textStrike'] == true;
        final layout = TextPainter(
          text: documentTextSpan(
            object.text,
            object.textRuns,
            documentTextStyle(object),
          ),
          textDirection: TextDirection.ltr,
          textAlign: documentTextAlign(object.align),
        )..layout(maxWidth: object.width);
        object.height = object.kind == 'memo'
            ? math.max(object.height, layout.height + 16)
            : layout.height.ceilToDouble() + 2;
        layout.dispose();
        if (object.body) {
          final doc = c.data.documents[widget.documentId]!;
          reflowBody(doc, page, updatedBody(doc, object));
        } else if (_inlineNew)
          page.objects.add(object);
        if (object.kind == 'memo') {
          selected
            ..clear()
            ..add(object.id);
        }
      },
      documentId: widget.documentId,
      pageId: widget.pageId,
    );
  }

  Future<void> _figure(Rect r) async {
    if (widget.pdf == null || page.source == null) return;
    final hash = await widget.pdf!.extractFigure(page, r);
    if (hash == null || !mounted) return;
    await panel<void>(
      context,
      'Figure',
      (ctx) => Column(
        children: [
          ListTile(
            leading: const Icon(Icons.picture_in_picture_alt),
            title: const Text('그림 띄우기'),
            onTap: () {
              c.data.figures.add(
                FigureWindow(
                  assets: [hash],
                  width: math.min(r.width, 420),
                  height: math.min(r.height, 420),
                ),
              );
              c.changed();
              Navigator.pop(ctx);
            },
          ),
          ListTile(
            leading: const Icon(Icons.open_with),
            title: const Text('객체로 편집'),
            onTap: () {
              c.mutatePage(
                (p) {
                  p.objects.add(
                    PageObject(
                      kind: 'mask',
                      x: r.left,
                      y: r.top,
                      width: r.width,
                      height: r.height,
                    ),
                  );
                  p.objects.add(
                    PageObject(
                      kind: 'image',
                      annotation: true,
                      asset: hash,
                      x: r.left,
                      y: r.top,
                      width: r.width,
                      height: r.height,
                      sourceRect: r,
                    ),
                  );
                },
                documentId: widget.documentId,
                pageId: widget.pageId,
              );
              Navigator.pop(ctx);
            },
          ),
        ],
      ),
    );
  }

  Future<void> _longPress(Offset at) async {
    if (c.locked || c.laser) return;
    final object = page.objects.reversed
        .where((o) => o.kind != 'mask' && o.rect.contains(at))
        .firstOrNull;
    if (object != null) {
      selected
        ..clear()
        ..add(object.id);
      live.value++;
      final box = context.findRenderObject() as RenderBox;
      await _objectMenu(object, box.localToGlobal(at * scale));
      return;
    }
    if (widget.pdf == null) return;
    final hits = await (_text ??= widget.pdf!
        .text(page)
        .catchError((Object _) => <TextHit>[]));
    if (!mounted) return;
    final hit = hits.where((h) => h.rect.inflate(8).contains(at)).firstOrNull;
    if (hit == null) return;
    final match = RegExp(
      r'(?:Fig(?:ure)?\.?|그림)\s*(\d+)',
      caseSensitive: false,
    ).firstMatch(hit.text);
    final textSelection =
        c.data.documents[widget.documentId]?.isPdf == true &&
        WorkspaceController.selectionTools.contains(c.tool);
    if (match == null && !textSelection) return;
    await panel<void>(
      context,
      'PDF 텍스트',
      (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (textSelection) ...[
            SelectableText(hit.text),
            ListTile(
              leading: const Icon(Icons.copy),
              title: const Text('텍스트 복사'),
              onTap: () {
                Clipboard.setData(ClipboardData(text: hit.text));
                Navigator.pop(ctx);
              },
            ),
          ],
          if (match != null)
            ListTile(
              leading: const Icon(Icons.picture_in_picture_alt),
              title: const Text('그림 띄우기'),
              onTap: () async {
                Navigator.pop(ctx);
                await _findFigure(match.group(1)!);
              },
            ),
        ],
      ),
    );
  }

  Future<void> _findFigure(String number) async {
    final doc = c.data.documents[widget.documentId]!;
    final known = (doc.metadata['figures'] as Map?)?[number];
    if (known is String) {
      c.data.figures.add(FigureWindow(assets: [known]));
      c.changed();
      return;
    }
    for (final p in doc.pages) {
      final hits = await widget.pdf!.text(p);
      final caption = hits
          .where(
            (h) => RegExp(
              '^(Fig(ure)?[.]?\\s*$number(?:[. :]|\\b)|그림\\s*$number)',
              caseSensitive: false,
            ).hasMatch(h.text.trim()),
          )
          .firstOrNull;
      if (caption != null) {
        if (!mounted) return;

        // Caption geometry provides a conservative candidate, which the user
        // can replace with an exact region using the Figure selection tool.
        final top = math.max(
          0.0,
          caption.rect.top - math.min(p.height * .55, 420),
        );
        await _figureForPage(
          p,
          Rect.fromLTRB(20, top, p.width - 20, caption.rect.top),
          number: number,
        );
        return;
      }
    }
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Figure 영역을 직접 지정해 주세요.')));
      c.setTool(InkTool.figure);
    }
  }

  Future<void> _figureForPage(NotePage p, Rect rect, {String? number}) async {
    if (rect.height < 10) return;
    final hash = await widget.pdf!.extractFigure(p, rect);
    if (hash == null || !mounted) return;
    await panel<void>(
      context,
      'Figure',
      (ctx) => Column(
        children: [
          SizedBox(
            height: 220,
            child: Image.file(widget.pdf!.asset(hash), fit: BoxFit.contain),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              ToolButton(
                label: '영역 다시 지정',
                icon: Icons.crop_free,
                onTap: () {
                  Navigator.pop(ctx);
                  c.setPage(
                    c.data.documents[widget.documentId]!.pages.indexOf(p),
                  );
                  c.setTool(InkTool.figure);
                },
              ),
              const SizedBox(width: 12),
              ToolButton(
                label: '그림 띄우기',
                icon: Icons.check,
                onTap: () {
                  if (number != null)
                    (c
                                .data
                                .documents[widget.documentId]!
                                .metadata['figures'] ??=
                            <String, dynamic>{})[number] =
                        hash;
                  c.data.figures.add(FigureWindow(assets: [hash]));
                  c.changed();
                  Navigator.pop(ctx);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _objectMenu(PageObject object, Offset anchor) async {
    final option = await contextMenu<String>(context, anchor, [
      const PopupMenuItem(value: 'edit', child: Text('수정')),
      const PopupMenuItem(value: 'copy', child: Text('복제')),
      const PopupMenuItem(value: 'delete', child: Text('삭제')),
      const PopupMenuItem(value: 'more', child: Text('더보기')),
    ]);
    if (!mounted || option == null || c.locked) return;
    switch (option) {
      case 'edit':
        if (object.kind == 'shape') {
          await _shapeProperties(object);
        } else if (object.kind == 'text' || object.kind == 'memo') {
          await _editText(object);
        } else if (object.kind == 'equation') {
          await _editEquation(object);
        } else if (object.kind == 'image') {
          cropImage(object);
        }
      case 'copy':
        c.mutatePage(
          (page) => page.objects.add(
            PageObject.fromJson(object.toJson())
              ..id = newId()
              ..x += 16
              ..y += 16,
          ),
          documentId: widget.documentId,
          pageId: widget.pageId,
        );
      case 'delete':
        if (await confirmDelete(context, '선택한 객체를 삭제할까요?') && mounted) {
          c.mutatePage(
            (page) {
              page.objects.removeWhere((item) => item.id == object.id);
              page.effects.removeWhere(
                (effect) => effect.objectId == object.id,
              );
            },
            documentId: widget.documentId,
            pageId: widget.pageId,
          );
          selected.remove(object.id);
        }
      case 'more':
        await _selectionMenu();
    }
  }

  Future<void> _selectionMenu() async {
    if (!mounted || selected.isEmpty) return;
    await panel<void>(
      context,
      '선택',
      (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 8,
            children: [
              ToolButton(
                label: '복제',
                icon: Icons.copy,
                onTap: () {
                  c.checkpoint(widget.documentId);
                  final originals = page.objects
                      .where((o) => selected.contains(o.id))
                      .toList();
                  for (final o in originals) {
                    final clone = PageObject.fromJson(o.toJson())
                      ..id = newId()
                      ..x += 16
                      ..y += 16;
                    page.objects.add(clone);
                  }
                  for (final s
                      in page.strokes
                          .where((s) => selected.contains(s.id))
                          .toList()) {
                    final clone = InkStroke.fromJson(s.toJson())..id = newId();
                    clone.points = clone.points
                        .map(
                          (p) => InkPoint(p.x + 16, p.y + 16, p.p, p.t, p.tilt),
                        )
                        .toList();
                    page.strokes.add(clone);
                  }
                  c.changed();
                  Navigator.pop(ctx);
                },
              ),
              ToolButton(
                label: '그룹',
                icon: Icons.group_work_outlined,
                onTap: () {
                  c.checkpoint(widget.documentId);
                  final id = newId();
                  for (final o in page.objects.where(
                    (o) => selected.contains(o.id),
                  ))
                    o.groupId = id;
                  for (final s in page.strokes.where(
                    (s) => selected.contains(s.id),
                  ))
                    s.groupId = id;
                  c.changed();
                  Navigator.pop(ctx);
                },
              ),
              ToolButton(
                label: '그룹 해제',
                icon: Icons.workspaces_outline,
                onTap: () {
                  c.checkpoint(widget.documentId);
                  for (final o in page.objects.where(
                    (o) => selected.contains(o.id),
                  ))
                    o.groupId = null;
                  for (final s in page.strokes.where(
                    (s) => selected.contains(s.id),
                  ))
                    s.groupId = null;
                  c.changed();
                  Navigator.pop(ctx);
                },
              ),
              ToolButton(
                label: '크기 · 회전',
                icon: Icons.transform,
                onTap: () {
                  Navigator.pop(ctx);
                  _transformSelection();
                },
              ),
              ToolButton(
                label: '삭제',
                icon: Icons.delete_outline,
                onTap: () {
                  c.checkpoint(widget.documentId);
                  page.objects.removeWhere((o) => selected.contains(o.id));
                  page.strokes.removeWhere((s) => selected.contains(s.id));
                  page.effects.removeWhere(
                    (e) => selected.contains(e.objectId),
                  );
                  selected.clear();
                  c.changed();
                  Navigator.pop(ctx);
                },
              ),
              ToolButton(
                label: '선택 해제',
                icon: Icons.deselect,
                onTap: () {
                  selected.clear();
                  live.value++;
                  Navigator.pop(ctx);
                },
              ),
            ],
          ),
          for (final o in page.objects.where(
            (o) => selected.contains(o.id),
          )) ...[
            if (o.kind == 'text')
              ListTile(
                leading: const Icon(Icons.font_download_outlined),
                title: const Text('글자 설정'),
                onTap: () {
                  Navigator.pop(ctx);
                  _textSettings(o);
                },
              ),
            if (o.kind == 'text')
              ListTile(
                leading: const Icon(Icons.edit),
                title: const Text('텍스트 편집'),
                onTap: () async {
                  Navigator.pop(ctx);
                  final text = await askText(
                    context,
                    '글자',
                    value: o.text,
                    label: '내용',
                    multiline: true,
                  );
                  if (text != null) {
                    c.checkpoint(widget.documentId);
                    o.text = text;
                    c.changed();
                  }
                },
              ),
            if (o.kind == 'equation')
              ListTile(
                leading: const Icon(Icons.functions),
                title: const Text('수식 편집'),
                onTap: () {
                  Navigator.pop(ctx);
                  _editEquation(o);
                },
              ),
            if (o.kind == 'image')
              ListTile(
                leading: const Icon(Icons.picture_in_picture_alt),
                title: const Text('그림 띄우기'),
                onTap: () {
                  if (o.asset != null)
                    c.data.figures.add(FigureWindow(assets: [o.asset!]));
                  c.changed();
                  Navigator.pop(ctx);
                },
              ),
            if (o.kind == 'image')
              ListTile(
                leading: const Icon(Icons.crop),
                title: const Text('자르기'),
                onTap: () {
                  Navigator.pop(ctx);
                  cropImage(o);
                },
              ),
          ],
          if (page.objects.any((o) => selected.contains(o.id)))
            ListTile(
              leading: const Icon(Icons.animation),
              title: const Text('애니메이션'),
              onTap: () {
                Navigator.pop(ctx);
                _animation();
              },
            ),
        ],
      ),
    );
  }

  Future<void> _textSettings(PageObject text) async {
    final platform = Theme.of(context).platform;
    final fonts = switch (platform) {
      TargetPlatform.windows => const [
        ('고딕', 'Malgun Gothic'),
        ('명조', 'Batang'),
        ('손글씨', 'Gungsuh'),
      ],
      TargetPlatform.macOS || TargetPlatform.iOS => const [
        ('고딕', 'Apple SD Gothic Neo'),
        ('명조', 'AppleMyungjo'),
      ],
      TargetPlatform.android => const [
        ('고딕', 'sans-serif'),
        ('명조', 'serif'),
        ('손글씨', 'cursive'),
      ],
      _ => const [('고딕', 'Noto Sans CJK KR'), ('명조', 'Noto Serif CJK KR')],
    };
    void update(void Function() mutate, StateSetter redraw) {
      if (c.locked || !page.objects.contains(text)) return;
      c.checkpoint(widget.documentId);
      mutate();
      c.changed();
      redraw(() {});
    }

    await panel<void>(
      context,
      '글자 설정',
      (context) => StatefulBuilder(
        builder: (context, redraw) {
          final theme = Theme.of(context);
          final font = text.fontFamily ?? fonts.first.$2;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 56,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '안녕하세요, 282Hz입니다',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: font,
                    fontSize: text.fontSize.clamp(12.0, 27.0),
                    color: Color(text.color),
                    fontWeight: text.bold ? FontWeight.bold : FontWeight.normal,
                    fontStyle: text.italic
                        ? FontStyle.italic
                        : FontStyle.normal,
                    decoration: TextDecoration.combine([
                      if (text.underline) TextDecoration.underline,
                      if (text.strike) TextDecoration.lineThrough,
                    ]),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              OptionRow(
                label: '글꼴',
                choices: [for (final (label, family) in fonts) (family, label)],
                isSelected: (value) => font == value,
                onChanged: (value) =>
                    update(() => text.fontFamily = value, redraw),
              ),
              Row(
                children: [
                  SizedBox(
                    width: 65,
                    child: Text('글자 크기', style: theme.textTheme.bodySmall),
                  ),
                  Expanded(
                    child: Slider(
                      value: text.fontSize.clamp(8.0, 72.0),
                      min: 8,
                      max: 72,
                      divisions: 64,
                      onChangeStart: (_) {
                        if (!c.locked) c.checkpoint(widget.documentId);
                      },
                      onChanged: (value) {
                        if (c.locked || !page.objects.contains(text)) return;
                        text.fontSize = value;
                        c.changed();
                        redraw(() {});
                      },
                    ),
                  ),
                  Container(
                    width: 48,
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: theme.colorScheme.outlineVariant,
                      ),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      '${text.fontSize.round()} pt',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
              OptionRow(
                label: '서식',
                choices: const [(0, 'B'), (1, 'I'), (2, 'U'), (3, 'S')],
                isSelected: (value) => [
                  text.bold,
                  text.italic,
                  text.underline,
                  text.strike,
                ][value],
                onChanged: (value) => update(() {
                  switch (value) {
                    case 0:
                      text.bold = !text.bold;
                    case 1:
                      text.italic = !text.italic;
                    case 2:
                      text.underline = !text.underline;
                    case 3:
                      text.strike = !text.strike;
                  }
                }, redraw),
              ),
              OptionRow(
                label: '정렬',
                choices: const [
                  ('left', '왼쪽'),
                  ('center', '가운데'),
                  ('right', '오른쪽'),
                ],
                isSelected: (value) => text.align == value,
                onChanged: (value) => update(() => text.align = value, redraw),
              ),
              OptionRow(
                label: '줄 간격',
                choices: const [(1.15, '좁게'), (1.35, '보통'), (1.65, '넓게')],
                isSelected: (value) => text.lineHeight == value,
                onChanged: (value) =>
                    update(() => text.lineHeight = value, redraw),
              ),
              SwatchRow(
                colors: const [
                  0xff29333d,
                  0xffffffff,
                  0xffb75e54,
                  0xffc6a555,
                  0xff6d91a9,
                  0xff729581,
                ],
                selected: text.color,
                onChanged: (value) => update(() => text.color = value, redraw),
                onCustom: () async {
                  final value = await colorPanel(
                    context,
                    c,
                    initial: text.color,
                  );
                  if (context.mounted && value != null)
                    update(() => text.color = value, redraw);
                },
              ),
            ],
          );
        },
      ),
    );
  }

  void _transformSelection() {
    var factor = 1.0, angle = 0.0, fontSize = 18.0;
    panel<void>(
      context,
      '크기 · 회전',
      (ctx) => StatefulBuilder(
        builder: (context, set) => Column(
          children: [
            const Text('크기'),
            Slider(
              value: factor,
              min: .2,
              max: 3,
              onChanged: (v) => set(() => factor = v),
            ),
            const Text('회전'),
            Slider(
              value: angle,
              min: -math.pi,
              max: math.pi,
              onChanged: (v) => set(() => angle = v),
            ),
            if (page.objects.any(
              (o) => selected.contains(o.id) && o.kind == 'text',
            )) ...[
              const Text('글자 크기'),
              Slider(
                value: fontSize,
                min: 8,
                max: 72,
                onChanged: (v) => set(() => fontSize = v),
              ),
              Wrap(
                children: [
                  for (final align in ['left', 'center', 'right'])
                    IconButton(
                      onPressed: () {
                        c.checkpoint(widget.documentId);
                        for (final o in page.objects.where(
                          (o) => selected.contains(o.id),
                        ))
                          o.align = align;
                        c.changed();
                      },
                      icon: Icon(
                        align == 'left'
                            ? Icons.format_align_left
                            : align == 'center'
                            ? Icons.format_align_center
                            : Icons.format_align_right,
                      ),
                    ),
                ],
              ),
              Wrap(
                children: [
                  for (final prefix in ['• ', '1. '])
                    TextButton(
                      onPressed: () {
                        c.checkpoint(widget.documentId);
                        for (final o in page.objects.where(
                          (o) => selected.contains(o.id) && o.kind == 'text',
                        ))
                          o.text = o.text
                              .split('\n')
                              .asMap()
                              .entries
                              .map(
                                (e) =>
                                    '${prefix == '1. ' ? '${e.key + 1}. ' : prefix}${e.value}',
                              )
                              .join('\n');
                        c.changed();
                      },
                      child: Text(prefix),
                    ),
                ],
              ),
            ],
            FilledButton(
              onPressed: () {
                c.checkpoint(widget.documentId);
                final all =
                    page.objects
                        .where((o) => selected.contains(o.id))
                        .map((o) => o.rect)
                        .toList()
                      ..addAll(
                        page.strokes
                            .where((s) => selected.contains(s.id))
                            .map((s) => s.bounds),
                      );
                if (all.isNotEmpty) {
                  final center = all
                      .reduce((a, b) => a.expandToInclude(b))
                      .center;
                  Offset transform(Offset p) {
                    final d = (p - center) * factor;
                    return center +
                        Offset(
                          d.dx * math.cos(angle) - d.dy * math.sin(angle),
                          d.dx * math.sin(angle) + d.dy * math.cos(angle),
                        );
                  }

                  for (final o in page.objects.where(
                    (o) => selected.contains(o.id),
                  )) {
                    final v = transform(o.rect.center);
                    o.width *= factor;
                    o.height *= factor;
                    o.x = v.dx - o.width / 2;
                    o.y = v.dy - o.height / 2;
                    o.rotation += angle;
                    if (o.kind == 'text')
                      o.fontSize = fontSize;
                    else if (o.kind == 'equation')
                      o.fontSize *= factor;
                  }
                  for (final s in page.strokes.where(
                    (s) => selected.contains(s.id),
                  )) {
                    s.points = s.points.map((p) {
                      final v = transform(p.offset);
                      return InkPoint(v.dx, v.dy, p.p, p.t, p.tilt);
                    }).toList();
                    s.width *= factor;
                  }
                }
                c.changed();
                Navigator.pop(ctx);
              },
              child: const Text('적용'),
            ),
          ],
        ),
      ),
    );
  }

  void _animation() {
    var automatic = false;
    var speed = 650;
    panel<void>(
      context,
      '애니메이션',
      (context) => StatefulBuilder(
        builder: (context, update) => Column(
          children: [
            Wrap(
              spacing: 5,
              children: [
                for (final (auto, name) in const [(false, '터치'), (true, '자동')])
                  ChoiceChip(
                    label: Text(name),
                    selected: automatic == auto,
                    onSelected: (_) => update(() => automatic = auto),
                  ),
                for (final (duration, name) in const [
                  (300, '빠르게'),
                  (650, '보통'),
                  (1000, '느리게'),
                ])
                  ChoiceChip(
                    label: Text(name),
                    selected: duration == speed,
                    onSelected: (_) => update(() => speed = duration),
                  ),
              ],
            ),
            for (final kind in EffectKind.values)
              ListTile(
                title: Text(['나타나기', '사라지기', '페이드', '이동'][kind.index]),
                onTap: () {
                  c.mutatePage(
                    (page) {
                      for (final object in page.objects.where(
                        (object) => selected.contains(object.id),
                      )) {
                        page.effects.add(
                          PageEffect(
                            objectId: object.id,
                            kind: kind,
                            automatic: automatic,
                            milliseconds: speed,
                          ),
                        );
                      }
                    },
                    documentId: widget.documentId,
                    pageId: widget.pageId,
                  );
                  Navigator.pop(context);
                },
              ),
          ],
        ),
      ),
    );
  }

  void cropImage(PageObject object) {
    var inset = 0.0;
    panel<void>(
      context,
      '자르기',
      (ctx) => StatefulBuilder(
        builder: (context, set) => Column(
          children: [
            Slider(
              value: inset,
              max: .4,
              label: '${(inset * 100).round()}%',
              onChanged: (v) => set(() => inset = v),
            ),
            FilledButton(
              onPressed: () async {
                if (widget.pdf == null || object.asset == null) return;
                final image = await widget.pdf!.decode(
                  await widget.pdf!.asset(object.asset!).readAsBytes(),
                );
                final recorder = ui.PictureRecorder();
                final canvas = Canvas(recorder);
                final src = Rect.fromLTWH(
                  image.width * inset,
                  image.height * inset,
                  image.width * (1 - inset * 2),
                  image.height * (1 - inset * 2),
                );
                canvas.drawImageRect(
                  image,
                  src,
                  Rect.fromLTWH(0, 0, src.width, src.height),
                  Paint(),
                );
                final picture = recorder.endRecording();
                final cropped = await picture.toImage(
                  src.width.round(),
                  src.height.round(),
                );
                final bytes = await cropped.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                if (bytes != null) {
                  c.checkpoint(widget.documentId);
                  object.asset = await widget.pdf!.store.putBlob(
                    bytes.buffer.asUint8List(),
                  );
                  object.width *= 1 - inset * 2;
                  object.height *= 1 - inset * 2;
                  c.changed();
                }
                image.dispose();
                cropped.dispose();
                picture.dispose();
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('적용'),
            ),
          ],
        ),
      ),
    );
  }
}

class GridPainter extends CustomPainter {
  const GridPainter(this.preset, {this.pageWidth = 0, this.preview = false});
  final GridPreset preset;
  final double pageWidth;
  final bool preview;

  @override
  void paint(Canvas canvas, Size size) {
    final step = preview
        ? 3 + preset.mm * .7
        : preset.mm * 72 / 25.4 * size.width / pageWidth;
    if (step < 1 || !step.isFinite) return;
    final pen = Paint()
      ..color = const Color(0xffa89b82).withValues(alpha: .44)
      ..strokeWidth = .55;
    for (var y = step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), pen);
    }
    if (preset.square) {
      for (var x = step; x < size.width; x += step) {
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), pen);
      }
    }
  }

  @override
  bool shouldRepaint(covariant GridPainter old) =>
      old.preset != preset || old.pageWidth != pageWidth;
}

class PaperPainter extends CustomPainter {
  final NotePage page;
  final bool hide;
  PaperPainter(this.page, {this.hide = false});
  @override
  void paint(Canvas canvas, Size size) {
    if (hide || page.background == BackgroundKind.blank) return;
    canvas.save();
    canvas.scale(size.width / page.width);
    final pen = Paint()
      ..color = const Color(0xffb8cbd3).withValues(alpha: .6)
      ..strokeWidth = .55;
    final step = page.backgroundSpacing;
    if (page.background == BackgroundKind.dotted) {
      for (var x = step; x < page.width; x += step)
        for (var y = step; y < page.height; y += step)
          canvas.drawCircle(Offset(x, y), .85, pen);
    } else {
      for (var y = step * 2; y < page.height - 20; y += step)
        canvas.drawLine(Offset(20, y), Offset(page.width - 20, y), pen);
      if (page.background == BackgroundKind.grid)
        for (var x = step; x < page.width; x += step)
          canvas.drawLine(Offset(x, 20), Offset(x, page.height - 20), pen);
      if (page.background == BackgroundKind.cornell) {
        canvas.drawLine(
          Offset(page.width * .25, 20),
          Offset(page.width * .25, page.height - 100),
          pen,
        );
        canvas.drawLine(
          Offset(20, page.height - 100),
          Offset(page.width - 20, page.height - 100),
          pen,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PaperPainter old) => true;
}

class InkPainter extends CustomPainter {
  final String? editingText;
  final NotePage page;
  final WorkspaceController controller;
  final Set<String> selected;
  final InkStroke? draft;
  final PageObject? heldShape;
  final List<PageObject> shapeDraft;
  final List<Offset> selection, guides;
  final double scale, progress;
  final int effectStep, transitionIndex;
  final bool presenting, transitionForward, readOnly;
  InkPainter(
    this.page,
    this.controller, {
    this.editingText,
    this.selected = const {},
    this.draft,
    this.heldShape,
    this.shapeDraft = const [],
    this.selection = const [],
    this.scale = 1,
    this.guides = const [],
    this.effectStep = 999,
    this.presenting = false,
    this.readOnly = false,
    this.progress = 1,
    this.transitionIndex = -1,
    this.transitionForward = true,
  });
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(scale);
    final focus = controller.session['focusHit'] as Map?;
    if (!presenting && !readOnly && focus?['page'] == page.id) {
      final r = focus!['rect'] as List;
      canvas.drawRect(
        Rect.fromLTWH(
          (r[0] as num).toDouble(),
          (r[1] as num).toDouble(),
          (r[2] as num).toDouble(),
          (r[3] as num).toDouble(),
        ).inflate(2),
        Paint()..color = photoYellow.withValues(alpha: .3),
      );
    }
    if (readOnly || !controller.hideInk)
      for (final o in page.objects.where((o) => o.kind == 'mask'))
        canvas.drawRect(o.rect, Paint()..color = Color(page.paperColor));
    if (readOnly || !controller.hideInk) {
      for (final stroke in page.strokes) drawStroke(canvas, stroke);
      if (draft != null) drawStroke(canvas, draft!);
    }
    for (final o in [
      ...page.objects.where(
        (o) =>
            o.kind != 'mask' &&
            (o.id != editingText || o.kind == 'memo') &&
            (readOnly || !controller.hideInk || !o.annotation),
      ),
      if (heldShape != null && !controller.hideInk) heldShape!,
      if (!controller.hideInk) ...shapeDraft,
    ]) {
      final style = presenting
          ? objectAnimation(
              o,
              page,
              effectStep,
              transitionIndex,
              progress,
              transitionForward,
            )
          : (true, 1.0, 0.0);
      if (!style.$1 || style.$2 <= 0) continue;
      canvas.save();
      canvas.translate(style.$3, 0);
      canvas.saveLayer(
        o.rect.inflate(100),
        Paint()..color = Colors.white.withValues(alpha: style.$2),
      );
      canvas.translate(o.rect.center.dx, o.rect.center.dy);
      canvas.rotate(o.rotation);
      canvas.translate(-o.width / 2, -o.height / 2);
      if (o.kind == 'memo') {
        final w = o.collapsed ? math.min(120.0, o.width) : o.width,
            h = o.collapsed ? 32.0 : o.height;
        final paper = Path()
          ..moveTo(0, 0)
          ..lineTo(w - 16, 0)
          ..lineTo(w, 16)
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close();
        canvas.drawPath(paper, Paint()..color = const Color(0xffead9a9));
        canvas.drawPath(
          Path()
            ..moveTo(w - 16, 0)
            ..lineTo(w - 16, 16)
            ..lineTo(w, 16)
            ..close(),
          Paint()
            ..shader = const LinearGradient(
              colors: [Color(0xffb59a5d), Color(0xffffedc0)],
            ).createShader(Rect.fromLTWH(w - 16, 0, 16, 16)),
        );
        if (o.collapsed) {
          final label = TextPainter(
            text: TextSpan(
              text: o.text.split('\n').first,
              style: const TextStyle(fontSize: 12, color: graphite),
            ),
            maxLines: 1,
            ellipsis: '…',
            textDirection: TextDirection.ltr,
          )..layout(maxWidth: math.max(1, w - 32));
          label.paint(canvas, const Offset(6, 7));
          label.dispose();
        }
      }
      if (o.id != editingText &&
          (o.kind == 'text' || o.kind == 'memo' && !o.collapsed)) {
        final text =
            TextPainter(
              text: documentTextSpan(
                o.text,
                o.textRuns,
                documentTextStyle(
                  o,
                  fallbackFont: controller.settings['fontFamily'] as String?,
                ),
              ),
              textDirection: TextDirection.ltr,
              textAlign: documentTextAlign(o.align),
            )..layout(
              maxWidth: o.kind == 'memo' ? math.max(1, o.width - 16) : o.width,
            );
        text.paint(canvas, o.kind == 'memo' ? const Offset(8, 8) : Offset.zero);
        text.dispose();
      } else if (o.kind == 'shape') {
        drawShape(canvas, o);
      }
      canvas.restore();
      canvas.restore();
      if (selected.contains(o.id) && !presenting) {
        canvas.drawRect(
          o.rect.inflate(3),
          Paint()
            ..color = photoYellow
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5 / scale,
        );
      }
    }
    if (!presenting)
      for (final s in page.strokes.where((s) => selected.contains(s.id)))
        canvas.drawRect(
          s.bounds.inflate(3),
          Paint()
            ..color = photoYellow
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5 / scale,
        );
    if (selection.length > 1 && draft == null) {
      final path = Path();
      if (controller.tool == InkTool.rectangleSelect) {
        path.addRect(Rect.fromPoints(selection.first, selection.last));
      } else {
        path.moveTo(selection.first.dx, selection.first.dy);
        for (final p in selection.skip(1)) path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = opticalBlue
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1 / scale,
      );
    }
    for (final line in guides) {
      canvas.drawLine(
        line.dx < 0 ? Offset(0, line.dy) : Offset(line.dx, 0),
        line.dx < 0
            ? Offset(page.width, line.dy)
            : Offset(line.dx, page.height),
        Paint()
          ..color = opticalBlue
          ..strokeWidth = .7 / scale,
      );
    }
    if (controller.guides && !presenting && !readOnly) {
      final paint = Paint()
        ..color = opticalBlue.withValues(alpha: .6)
        ..strokeWidth = .6;
      canvas.drawLine(
        Offset(0, page.height / 2),
        Offset(page.width, page.height / 2),
        paint,
      );
      for (var x = 0.0; x < page.width; x += 10)
        canvas.drawLine(Offset(x, 0), Offset(x, x % 50 == 0 ? 16 : 8), paint);
      canvas.drawArc(
        Rect.fromCircle(
          center: Offset(page.width / 2, page.height / 2),
          radius: 70,
        ),
        math.pi,
        math.pi,
        false,
        paint..style = PaintingStyle.stroke,
      );
    }
    canvas.restore();
  }

  static void drawStroke(Canvas canvas, InkStroke stroke) {
    if (stroke.points.isEmpty) return;
    final highlight = stroke.tool == InkTool.highlighter;
    final pen = Paint()
      ..color = Color(stroke.color).withValues(
        alpha: highlight
            ? stroke.opacity
            : stroke.tool == InkTool.pencil
            ? .68
            : 1,
      )
      ..strokeCap = highlight ? StrokeCap.square : StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    if (highlight || stroke.tool == InkTool.underline) {
      final path = Path()..moveTo(stroke.points.first.x, stroke.points.first.y);
      for (final p in stroke.points.skip(1)) path.lineTo(p.x, p.y);
      canvas.drawPath(path, pen..strokeWidth = stroke.width);
      return;
    }
    if (stroke.points.length == 1) {
      canvas.drawCircle(
        stroke.points.first.offset,
        stroke.width / 2,
        pen..style = PaintingStyle.fill,
      );
      return;
    }
    for (var i = 1; i < stroke.points.length; i++) {
      final a = stroke.points[i - 1], b = stroke.points[i];
      canvas.drawLine(
        a.offset,
        b.offset,
        pen..strokeWidth = _strokeWidth(stroke, b),
      );
      if (stroke.tool == InkTool.crayon) {
        final noise = Paint()
          ..color = Colors.white.withValues(alpha: .25)
          ..strokeWidth = .25;
        canvas.drawLine(
          a.offset + const Offset(.7, .5),
          b.offset + const Offset(.7, .5),
          noise,
        );
      }
    }
  }

  static double _strokeWidth(InkStroke stroke, InkPoint b) {
    if (stroke.tool == InkTool.highlighter || stroke.tool == InkTool.underline)
      return stroke.width;
    final factor = switch (stroke.tool) {
      InkTool.fountain => .35 + b.p * 1.3,
      InkTool.brush => .2 + b.p * 2.2,
      InkTool.pencil => .45 + b.p * .65,
      InkTool.crayon => .8 + b.tilt * .35,
      _ => 1.0,
    };
    final pressure = stroke.pressure;
    final dynamicWidth = switch (pressure) {
      null => factor,
      0 => 1.0,
      1 => 1 + (factor - 1) * .6,
      2 => stroke.tool == InkTool.pen ? .45 + b.p * 1.1 : factor,
      _ =>
        (1 +
                ((stroke.tool == InkTool.pen ? .45 + b.p * 1.1 : factor) - 1) *
                    1.35)
            .clamp(.18, 3),
    };
    return stroke.width * dynamicWidth;
  }

  static void _addSegment(
    Path path,
    Offset from,
    Offset to,
    double width, {
    required bool round,
  }) {
    final length = (to - from).distance;
    final r = width / 2;
    if (length == 0) {
      path.addOval(Rect.fromCircle(center: from, radius: r));
      return;
    }
    final bounds = Rect.fromLTRB(-r, -r, length + r, r);
    final local = Path();
    if (round) {
      local.addRRect(RRect.fromRectAndRadius(bounds, Radius.circular(r)));
    } else {
      local.addRect(bounds);
    }
    final matrix = Matrix4.identity()
      ..translateByDouble(from.dx, from.dy, 0, 1)
      ..rotateZ((to - from).direction);
    path.addPath(local, Offset.zero, matrix4: matrix.storage);
  }

  static Path strokeSelectionPath(InkStroke stroke) {
    final path = Path();
    if (stroke.points.length == 1) {
      path.addOval(
        Rect.fromCircle(
          center: stroke.points.single.offset,
          radius: stroke.width / 2,
        ),
      );
    }
    for (var i = 1; i < stroke.points.length; i++) {
      _addSegment(
        path,
        stroke.points[i - 1].offset,
        stroke.points[i].offset,
        _strokeWidth(stroke, stroke.points[i]),
        round: stroke.tool != InkTool.highlighter,
      );
    }
    return path;
  }

  static Path objectSelectionPath(PageObject object) {
    var path = Path();
    if (object.kind != 'shape') {
      path.addRect(
        Offset.zero &
            (object.kind == 'memo' && object.collapsed
                ? const Size(22, 22)
                : Size(object.width, object.height)),
      );
    } else {
      final outline = _shapePath(object);
      if (object.shape == 'line' || object.shape == 'arrow') {
        for (final segment in outline.computeMetrics()) {
          final start = segment.getTangentForOffset(0);
          final end = segment.getTangentForOffset(segment.length);
          if (start != null && end != null) {
            _addSegment(
              path,
              start.position,
              end.position,
              object.lineWidth,
              round: false,
            );
          }
        }
      } else {
        path = outline;
      }
    }
    final matrix = Matrix4.identity()
      ..translateByDouble(object.rect.center.dx, object.rect.center.dy, 0, 1)
      ..rotateZ(object.rotation)
      ..translateByDouble(-object.width / 2, -object.height / 2, 0, 1);
    return path.transform(matrix.storage);
  }

  static bool matchesSelection(
    Path area,
    Path target, {
    required bool partial,
  }) {
    final targetBounds = target.getBounds();
    if (targetBounds.isEmpty || !area.getBounds().overlaps(targetBounds))
      return false;
    final result = Path.combine(
      partial ? PathOperation.intersect : PathOperation.difference,
      partial ? area : target,
      partial ? target : area,
    );
    return result.getBounds().isEmpty != partial;
  }

  static List<Offset> shapeVertices(PageObject object) {
    if (object.vertices.isNotEmpty) {
      return [
        for (final v in object.vertices)
          Offset(v.dx * object.width, v.dy * object.height),
      ];
    }
    final bounds = Offset.zero & Size(object.width, object.height);
    if (object.shape == 'line' || object.shape == 'arrow')
      return [bounds.topLeft, bounds.bottomRight];
    if (object.shape == 'rectangle' || object.shape == 'square') {
      return [
        bounds.topLeft,
        bounds.topRight,
        bounds.bottomRight,
        bounds.bottomLeft,
      ];
    }
    final count = switch (object.shape) {
      'triangle' => 3,
      'star' => 10,
      'hexagon' => 6,
      _ => 5,
    };
    return List.generate(count, (index) {
      final angle = -math.pi / 2 + index * math.pi * 2 / count;
      final factor = object.shape == 'star' && index.isOdd ? .381966 : 1.0;
      return bounds.center +
          Offset(
            math.cos(angle) * object.width / 2 * factor,
            math.sin(angle) * object.height / 2 * factor,
          );
    });
  }

  static Path _shapePath(PageObject object) {
    final path = Path();
    final line = object.shape == 'line' || object.shape == 'arrow';
    if (object.shape == 'circle' || object.shape == 'ellipse') {
      path.addOval(Offset.zero & Size(object.width, object.height));
    } else {
      final points = shapeVertices(object);
      if (line) {
        final from = points.first, to = points.last;
        path
          ..moveTo(from.dx, from.dy)
          ..lineTo(to.dx, to.dy);
        if (object.shape == 'arrow') {
          final angle = math.atan2(to.dy - from.dy, to.dx - from.dx);
          final size = math.min(
            6 + object.lineWidth * 2.5,
            (to - from).distance * .35,
          );
          for (final wing in [-.5, .5]) {
            final tip =
                to -
                Offset(math.cos(angle + wing), math.sin(angle + wing)) * size;
            path
              ..moveTo(tip.dx, tip.dy)
              ..lineTo(to.dx, to.dy);
          }
        }
      } else {
        for (var i = 0; i < points.length; i++) {
          final vertex = points[i];
          final before =
              points[(i - 1 + points.length) % points.length] - vertex;
          final after = points[(i + 1) % points.length] - vertex;
          final limit = math.min(before.distance, after.distance) / 2;
          void lineTo(Offset point) {
            if (i == 0) {
              path.moveTo(point.dx, point.dy);
            } else {
              path.lineTo(point.dx, point.dy);
            }
          }

          if (limit < 1e-6) {
            lineTo(vertex);
            continue;
          }
          final incoming = before / before.distance,
              outgoing = after / after.distance;
          final legacy = i < object.corners.length ? object.corners[i] : 0.0;
          if (object.fillet == null) {
            final offset = legacy.clamp(0.0, limit);
            final a = vertex + incoming * offset,
                b = vertex + outgoing * offset;
            lineTo(a);
            path.quadraticBezierTo(vertex.dx, vertex.dy, b.dx, b.dy);
            continue;
          }

          final angle = math.acos(
            (incoming.dx * outgoing.dx + incoming.dy * outgoing.dy).clamp(
              -1.0,
              1.0,
            ),
          );
          final cross = incoming.dx * outgoing.dy - incoming.dy * outgoing.dx;
          if (cross.abs() < 1e-6 || object.fillet! <= 0) {
            lineTo(vertex);
            continue;
          }
          final tangent = math.tan(angle / 2);
          final setback = math.min(limit, object.fillet! / tangent);
          final a = vertex + incoming * setback,
              b = vertex + outgoing * setback;
          lineTo(a);
          path.arcToPoint(
            b,
            radius: Radius.circular(setback * tangent),
            clockwise: cross < 0,
          );
        }
        path.close();
      }
    }
    return path;
  }

  static void drawShape(Canvas canvas, PageObject object) {
    final path = _shapePath(object);
    final line = object.shape == 'line' || object.shape == 'arrow';
    if (!line && object.fillColor != null)
      canvas.drawPath(path, Paint()..color = Color(object.fillColor!));
    final paint = Paint()
      ..color = Color(object.color)
      ..strokeWidth = object.lineWidth
      ..style = PaintingStyle.stroke;
    if (object.lineStyle == 'solid') {
      canvas.drawPath(path, paint);
    } else {
      final segment =
          (object.lineStyle == 'dot' ? 1.0 : 4.0) * object.lineWidth;
      final gap = object.lineWidth * 3;
      paint.strokeCap = StrokeCap.round;
      for (final metric in path.computeMetrics()) {
        for (var start = 0.0; start < metric.length; start += segment + gap) {
          canvas.drawPath(
            metric.extractPath(start, math.min(start + segment, metric.length)),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant InkPainter old) => true;
}

class LaserPainter extends CustomPainter {
  final List<List<Offset>> points;
  final double scale, opacity;
  final String style;
  final Color color;
  final double sizeMultiplier;
  LaserPainter(
    this.points,
    this.scale,
    this.opacity,
    this.style, {
    required this.color,
    required this.sizeMultiplier,
  });
  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty || points.last.isEmpty) return;
    canvas.save();
    canvas.scale(scale);
    final end = points.last.last;
    if (style == 'ring') {
      canvas.drawCircle(
        end,
        20 * sizeMultiplier,
        Paint()
          ..color = color.withValues(alpha: .7 * opacity)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
    } else if (style == 'dot') {
      canvas.drawCircle(
        end,
        5 * sizeMultiplier,
        Paint()..color = color.withValues(alpha: .9 * opacity),
      );
    } else {
      for (final stroke in points) {
        for (var i = 1; i < stroke.length; i++)
          canvas.drawLine(
            stroke[i - 1],
            stroke[i],
            Paint()
              ..color = color.withValues(alpha: opacity)
              ..strokeWidth = 3 * sizeMultiplier
              ..strokeCap = StrokeCap.round,
          );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant LaserPainter old) => true;
}

(bool, double, double) objectAnimation(
  PageObject object,
  NotePage page,
  int step,
  int transition,
  double progress,
  bool forward,
) {
  bool visible = true;
  double alpha = 1, dx = 0;
  for (var i = 0; i < page.effects.length; i++) {
    final effect = page.effects[i];
    if (effect.objectId != object.id) continue;
    final executed = i < step;
    if (effect.kind == EffectKind.disappear)
      visible = !executed;
    else if (effect.kind == EffectKind.move)
      dx = executed ? 40 : 0;
    else
      visible = executed;
    if (i == transition && progress < 1) {
      final t = forward ? progress : 1 - progress;
      if (effect.kind == EffectKind.fade) {
        visible = true;
        alpha = t;
      }
      if (effect.kind == EffectKind.disappear) {
        visible = true;
        alpha = 1 - t;
      }
      if (effect.kind == EffectKind.move) {
        visible = true;
        dx = 40 * t;
      }
    }
  }
  return (visible, alpha, dx);
}
