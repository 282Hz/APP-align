import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../core/ids.dart';
import '../../widgets/document_tools.dart';
import '../../app/theme.dart';
import '../../models/workspace.dart';
import '../../services/pdf_service.dart';
import '../../services/workspace_controller.dart';
import 'page_surface.dart';
import 'document_opening.dart';

class DocumentView extends StatefulWidget {
  final WorkspaceController controller;
  final PdfService? pdf;
  final String documentId;
  final void Function(double)? onScroll;
  final VoidCallback? onWriting;
  final bool readOnly;
  final double bottomOverlay;
  final Rect? openingOrigin;
  final VoidCallback? onOpeningComplete;
  const DocumentView({
    super.key,
    required this.controller,
    required this.documentId,
    this.pdf,
    this.onScroll,
    this.onWriting,
    this.readOnly = false,
    this.bottomOverlay = 0,
    this.openingOrigin,
    this.onOpeningComplete,
  });
  static double pageWidth(double viewportWidth, bool tablet) {
    final margin = viewportWidth < 500
        ? 36.0
        : tablet
        ? math.max(56.0, viewportWidth * .10)
        : math.max(52.0, viewportWidth * .18);
    return math.max(1, math.min(950, viewportWidth - margin));
  }

  @override
  State<DocumentView> createState() => DocumentViewState();
}

class DocumentViewState extends State<DocumentView>
    with SingleTickerProviderStateMixin {
  WorkspaceController get c => widget.controller;
  late ScrollController scroll;
  final transform = TransformationController();
  final _pageKeys = <String, GlobalKey<PageSurfaceState>>{};
  Timer? saveTimer;
  double _previous = 0, renderWidth = 700;
  int _requested = -1;
  int? _focusNonce;
  double _pull = 0;
  bool _touch = false;
  int _referencePage = 0;
  String? _openingPage;
  double _layoutWidth = 0;
  double? _zoomStart;
  _DoubleTouchZoom? _zoomRecognizer;
  int? _firstFinger, _writingPen;
  Offset? _touchDown, _lastTap;
  Duration? _lastTapAt, _touchDownAt;
  bool _touchMoved = false;
  final _pageFingers = <int>{};
  VelocityTracker? _pageVelocity;
  int? _pagePointer;
  int _scrollRequest = 0;
  bool _pageJump = false;
  int _turnDirection = 1;
  String? _turnPage;
  late final _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    value: 1,
  );

  Offset? _zoomScene;
  String get _scrollKey => widget.readOnly ? 'referenceScroll' : 'scroll';
  String get _zoomKey => widget.readOnly ? 'referenceZoom' : 'zoom';

  void cropImage(String pageId, PageObject object) =>
      _pageKeys[pageId]?.currentState?.cropImage(object);

  Rect visiblePageBounds(NotePage page) {
    final full = Offset.zero & Size(page.width, page.height);
    if (widget.readOnly || !mounted) return full;
    final viewport = context.findRenderObject();
    final surface = _pageKeys[page.id]?.currentContext?.findRenderObject();
    if (viewport is! RenderBox ||
        surface is! RenderBox ||
        !viewport.hasSize ||
        !surface.hasSize ||
        surface.size.isEmpty) {
      return full;
    }
    final topLeft = surface.globalToLocal(viewport.localToGlobal(Offset.zero));
    final bottomRight = surface.globalToLocal(
      viewport.localToGlobal(viewport.size.bottomRight(Offset.zero)),
    );
    final scale = page.width / surface.size.width;
    final visible = Rect.fromPoints(
      topLeft * scale,
      bottomRight * scale,
    ).intersect(full);
    return visible.isEmpty ? full : visible;
  }

  @override
  void initState() {
    super.initState();
    final positions = c.session[_scrollKey] as Map?;
    final saved = number(positions?[widget.documentId]);
    scroll = ScrollController(initialScrollOffset: saved)..addListener(_scroll);
    final savedTransform =
        (c.session[_zoomKey] as Map?)?[widget.documentId] as List?;
    if (savedTransform?.length == 16)
      transform.value = Matrix4.fromList(
        savedTransform!.map((v) => (v as num).toDouble()).toList(),
      );
    _requested = c.pageIndex(widget.documentId);
    if (widget.openingOrigin != null) {
      _openingPage = c.data.documents[widget.documentId]?.pages
          .elementAtOrNull(_requested)
          ?.id;
    }
  }

  void _scroll() {
    if (scroll.positions.length != 1) return;
    final offset = scroll.offset;
    widget.onScroll?.call(offset - _previous);
    _previous = offset;
    final doc = c.data.documents[widget.documentId];
    if (!_pageJump &&
        doc != null &&
        (widget.readOnly || c.activeId == widget.documentId)) {
      var top = 0.0, index = 0;
      for (var i = 0; i < doc.pages.length; i++) {
        final h =
            renderWidth *
                doc.pages[i].displayHeight /
                doc.pages[i].displayWidth +
            24;
        if (top + h > offset + 60) {
          index = i;
          break;
        }
        top += h;
        index = i;
      }
      if (widget.readOnly) {
        if (_referencePage != index && mounted)
          setState(() => _referencePage = index);
      } else if (index != c.pageIndex(widget.documentId)) {
        _requested = index;
        c.setPage(index, widget.documentId);
      }
    }
    (c.session[_scrollKey] ??= <String, dynamic>{})[widget.documentId] = offset;
    saveTimer?.cancel();
    saveTimer = Timer(const Duration(milliseconds: 400), () {
      if (mounted) c.changed();
    });
  }

  @override
  void dispose() {
    saveTimer?.cancel();
    scroll.dispose();
    transform.dispose();
    _turn.dispose();
    c.navigatingDocuments.remove(widget.documentId);
    super.dispose();
  }

  double pageOffset(int index) {
    final doc = c.data.documents[widget.documentId]!;
    var offset = 0.0;
    for (var i = 0; i < index; i++)
      offset +=
          renderWidth * doc.pages[i].displayHeight / doc.pages[i].displayWidth +
          24;
    return offset;
  }

  @override
  Widget build(BuildContext context) {
    final doc = c.data.documents[widget.documentId]!;
    final index = c.pageIndex(widget.documentId);
    if (!widget.readOnly && _requested != index) {
      _requested = index;
      final request = ++_scrollRequest;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted ||
            request != _scrollRequest ||
            scroll.positions.length != 1)
          return;
        _pageJump = true;
        final destination = pageOffset(index)
            .clamp(0.0, scroll.position.maxScrollExtent);
        if (MediaQuery.disableAnimationsOf(context)) {
          scroll.jumpTo(destination);
        } else {
          await scroll.animateTo(
            destination,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          );
        }
        if (mounted && request == _scrollRequest) _pageJump = false;
      });
    }
    return LayoutBuilder(
      builder: (context, box) {
        final tablet = MediaQuery.sizeOf(context).shortestSide >= 600;
        renderWidth = DocumentView.pageWidth(box.maxWidth, tablet);
        if (_layoutWidth != renderWidth) {
          final oldWidth = _layoutWidth;
          _layoutWidth = renderWidth;
          if (oldWidth > 0 && scroll.positions.length == 1) {
            final current = widget.readOnly ? _referencePage : index;
            final offset = scroll.offset;
            final nextTop = pageOffset(current);
            final oldTop =
                (nextTop - current * 24) * oldWidth / renderWidth +
                current * 24;
            final next = nextTop + (offset - oldTop) * renderWidth / oldWidth;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (scroll.positions.length == 1)
                scroll.jumpTo(next.clamp(0, scroll.position.maxScrollExtent));
            });
          }
        }
        final hit = c.session['focusHit'] as Map?;
        if (!widget.readOnly &&
            hit != null &&
            hit['doc'] == widget.documentId &&
            hit['nonce'] != _focusNonce) {
          _focusNonce = hit['nonce'] as int;
          final target = doc.pages.indexWhere((p) => p.id == hit['page']);
          if (target >= 0)
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (scroll.positions.length == 1)
                scroll.animateTo(
                  (pageOffset(target) +
                          (hit['rect'][1] as num) *
                              renderWidth /
                              doc.pages[target].width -
                          box.maxHeight * .25)
                      .clamp(0, scroll.position.maxScrollExtent),
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                );
            });
        }
        return RawGestureDetector(
          key: ValueKey(
            widget.readOnly
                ? 'reference-document-viewport'
                : 'document-viewport',
          ),
          gestures: <Type, GestureRecognizerFactory>{
            _DocumentNavigation:
                GestureRecognizerFactoryWithHandlers<_DocumentNavigation>(
                  _DocumentNavigation.new,
                  (recognizer) {
                    recognizer.blockSingle = () {
                      return !widget.readOnly &&
                          !c.locked &&
                          (c.laser ||
                              c.tool != InkTool.hand &&
                                  c.tool != InkTool.text &&
                                  (c.settings['inkInput'] == 'touch' ||
                                      c.settings['palmRejection'] == false));
                    };
                    recognizer.ignorePointer = (event) =>
                        c.manipulatingPointers.contains(event.pointer);
                    recognizer.canNavigate = () => _writingPen == null;
                    recognizer.canScroll = () => _writingPen == null;
                    recognizer.onSingleMove = (previous, current) {
                      final scale = transform.value.getMaxScaleOnAxis();
                      final delta = current - previous;
                      if (scale <= 1.001) {
                        if (!widget.readOnly &&
                            !c.locked &&
                            scroll.positions.length == 1 &&
                            scroll.offset >=
                                scroll.position.maxScrollExtent - .5 &&
                            delta.dy < 0) {
                          setState(() => _pull += -delta.dy);
                        } else if (_pull > 0 && delta.dy > 0) {
                          setState(() => _pull = math.max(0, _pull - delta.dy));
                        }
                        if (scroll.positions.length == 1)
                          scroll.jumpTo(
                            (scroll.offset - delta.dy).clamp(
                              0.0,
                              scroll.position.maxScrollExtent,
                            ),
                          );
                      } else {
                        final matrix = transform.value.clone();
                        final wanted = matrix.storage[13] + delta.dy;
                        final y = wanted.clamp(
                          box.maxHeight * (1 - scale),
                          0.0,
                        );
                        matrix.storage[12] = (matrix.storage[12] + delta.dx)
                            .clamp(box.maxWidth * (1 - scale), 0.0);
                        matrix.storage[13] = y;
                        transform.value = matrix;
                        if (scroll.positions.length == 1)
                          scroll.jumpTo(
                            (scroll.offset - (wanted - y) / scale).clamp(
                              0.0,
                              scroll.position.maxScrollExtent,
                            ),
                          );
                      }
                    };
                    recognizer.onSingleEnd = (velocity) {
                      if (velocity.dy.abs() > velocity.dx.abs() * 1.3 &&
                          velocity.dy.abs() > 150 &&
                          scroll.position is ScrollPositionWithSingleContext) {
                        (scroll.position as ScrollPositionWithSingleContext)
                            .goBallistic(
                              -velocity.dy /
                                  transform.value.getMaxScaleOnAxis(),
                            );
                      }
                      _saveZoom();
                    };

                    recognizer.onStart = () {
                      c.navigatingDocuments.add(widget.documentId);
                      _pull = 0;
                    };
                    recognizer
                      ..onUpdate = (oldCenter, center, factor) {
                        final oldScale = transform.value.getMaxScaleOnAxis();
                        final nextScale = (oldScale * factor).clamp(1.0, 5.0);
                        final scene = transform.toScene(oldCenter);
                        final oldTranslation = transform.value.storage[13];
                        final wantedY = center.dy - scene.dy * nextScale;
                        final nextY = wantedY.clamp(
                          box.maxHeight * (1 - nextScale),
                          0.0,
                        );
                        // At the transform edge continue moving the document's scroll
                        // offset; centroid pan and distance zoom remain simultaneous.
                        if (scroll.positions.length == 1 &&
                            (wantedY - nextY).abs() > .01) {
                          scroll.jumpTo(
                            (scroll.offset - (wantedY - nextY) / nextScale)
                                .clamp(0.0, scroll.position.maxScrollExtent),
                          );
                        }
                        transform.value = Matrix4.identity()
                          ..translateByDouble(
                            (center.dx - scene.dx * nextScale).clamp(
                              box.maxWidth * (1 - nextScale),
                              0.0,
                            ),
                            nextY,
                            0,
                            1,
                          )
                          ..scaleByDouble(nextScale, nextScale, 1, 1);
                        if (!oldTranslation.isFinite)
                          transform.value = Matrix4.identity();
                      }
                      ..onEnd = () {
                        c.navigatingDocuments.remove(widget.documentId);
                        _saveZoom();
                      };
                  },
                ),
            _DoubleTouchZoom:
                GestureRecognizerFactoryWithHandlers<_DoubleTouchZoom>(
                  _DoubleTouchZoom.new,
                  (recognizer) {
                    _zoomRecognizer = recognizer;
                    recognizer
                      ..anchorFor = (event) {
                        if (_writingPen != null ||
                            c.manipulatingPointers.contains(event.pointer))
                          return null;
                        final previous = _lastTapAt;
                        if (previous == null ||
                            event.timeStamp - previous >= kDoubleTapTimeout ||
                            (_lastTap! - event.localPosition).distance >= 32)
                          return null;
                        return _lastTap;
                      }
                      ..onUpdate = (anchor, distance) {
                        c.navigatingDocuments.add(widget.documentId);
                        _dragZoom(anchor, distance, box.biggest);
                      }
                      ..onEnd = () {
                        c.navigatingDocuments.remove(widget.documentId);
                        _zoomStart = null;
                        _zoomScene = null;
                        _saveZoom();
                      };
                  },
                ),
          },
          child: Listener(
            onPointerDown: _pointerDown,
            onPointerMove: (event) {
              if (_firstFinger == event.pointer &&
                  (event.localPosition - _touchDown!).distance > 5)
                _touchMoved = true;
              if (event.pointer == _pagePointer)
                _pageVelocity?.addPosition(
                  event.timeStamp,
                  event.localPosition,
                );
              _zoomRecognizer?.consider(event);
            },
            onPointerCancel: (event) {
              _releasePen(event);
              _finishPageSwipe(event, cancelled: true);
              _finishTap(event, cancelled: true);
            },
            onPointerUp: (event) {
              _releasePen(event);
              _finishPageSwipe(event);
              _finishTap(event);
              if (!widget.readOnly &&
                  _pull > 105 &&
                  !c.locked &&
                  event.kind == PointerDeviceKind.touch) {
                c.activate(widget.documentId);
                c.setPage(doc.pages.length - 1);
                final paper = switch (c.settings['defaultPaper']) {
                  'A5' => const Size(419.53, 595.28),
                  '16:9' => const Size(960, 540),
                  _ => const Size(595.28, 841.89),
                };
                c.addPage(size: paper);
              }
              if (_pull != 0) setState(() => _pull = 0);
            },
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (widget.readOnly ||
                    _zoomStart != null ||
                    c.laser ||
                    c.navigatingDocuments.contains(widget.documentId))
                  return false;
                if (n is ScrollUpdateNotification &&
                    _touch &&
                    n.metrics.pixels > n.metrics.maxScrollExtent &&
                    !c.locked)
                  setState(
                    () => _pull = n.metrics.pixels - n.metrics.maxScrollExtent,
                  );
                if (n is OverscrollNotification &&
                    _touch &&
                    n.overscroll > 0 &&
                    n.metrics.extentAfter == 0 &&
                    !c.locked)
                  setState(() => _pull += n.overscroll);
                return false;
              },
              child: _DocumentTransform(
                controller: transform,
                child: Stack(
                  children: [
                    ScrollConfiguration(
                      behavior: _DocumentScrollBehavior(penDown: true),
                      child: ListView.builder(
                        controller: scroll,
                        physics: const BouncingScrollPhysics(
                          parent: AlwaysScrollableScrollPhysics(),
                        ),
                        padding: EdgeInsets.only(
                          top: widget.readOnly ? 8 : 16,
                          bottom: widget.readOnly
                              ? 36
                              : math.max(60, widget.bottomOverlay),
                        ),
                        cacheExtent: 500,
                        findChildIndexCallback: (key) {
                          if (key is! ValueKey<String>) return null;
                          final index = doc.pages.indexWhere(
                            (page) => page.id == key.value,
                          );
                          return index < 0 ? null : index;
                        },
                        itemCount: doc.pages.length,
                        itemBuilder: (context, i) {
                          final p = doc.pages[i];
                          return Align(
                            key: ValueKey(p.id),
                            alignment: Alignment.topCenter,
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 24),
                              child: SizedBox(
                                width: renderWidth,
                                child: AspectRatio(
                                  aspectRatio: p.displayWidth / p.displayHeight,
                                  child: AnimatedBuilder(
                                    animation: _turn,
                                    builder: (context, child) =>
                                        _turnPage != p.id || _turn.isCompleted
                                        ? child!
                                        : Opacity(
                                            opacity: _turn.value,
                                            child: Transform.translate(
                                              offset: Offset(
                                                _turnDirection *
                                                    22 *
                                                    (1 - _turn.value),
                                                0,
                                              ),
                                              child: child,
                                            ),
                                          ),
                                    child: DocumentOpening(
                                      origin: p.id == _openingPage
                                          ? widget.openingOrigin
                                          : null,
                                      onComplete: widget.onOpeningComplete,
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: context.toolBackground,
                                        ),
                                        child: ColorFiltered(
                                          colorFilter:
                                              !widget.readOnly &&
                                                  c.settings['night'] == true
                                              ? const ColorFilter.matrix([
                                                  -1,
                                                  0,
                                                  0,
                                                  0,
                                                  275,
                                                  0,
                                                  -1,
                                                  0,
                                                  0,
                                                  280,
                                                  0,
                                                  0,
                                                  -1,
                                                  0,
                                                  285,
                                                  0,
                                                  0,
                                                  0,
                                                  1,
                                                  0,
                                                ])
                                              : const ColorFilter.mode(
                                                  Colors.transparent,
                                                  BlendMode.dst,
                                                ),
                                          child: RotatedBox(
                                            quarterTurns: p.quarterTurns,
                                            child: PageSurface(
                                              key: widget.readOnly
                                                  ? ValueKey(p.id)
                                                  : _pageKeys.putIfAbsent(
                                                      p.id,
                                                      GlobalKey<
                                                            PageSurfaceState
                                                          >
                                                          .new,
                                                    ),
                                              controller: c,
                                              documentId: doc.id,
                                              pageId: p.id,
                                              pdf: widget.pdf,
                                              onWriting: widget.onWriting,
                                              readOnly: widget.readOnly,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    if (widget.readOnly)
                      Positioned(
                        bottom: 5,
                        right: 34,
                        child: IgnorePointer(
                          child: Material(
                            color: Theme.of(context).colorScheme.surface,
                            borderRadius: BorderRadius.circular(5),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              child: Text(
                                '${_referencePage + 1} / ${doc.pages.length}',
                                style: const TextStyle(fontSize: 10),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (_pull > 20)
                      Positioned(
                        bottom: math.max(widget.bottomOverlay, 90) + 12,
                        left: box.maxWidth * .25,
                        width: box.maxWidth * .5,
                        child: Opacity(
                          opacity: (_pull / 105).clamp(.2, 1),
                          child: Container(
                            height: 38,
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: _pull > 105
                                    ? alignGold
                                    : Theme.of(context).colorScheme.outline,
                              ),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.add,
                                  size: 18,
                                  color: _pull > 105 ? alignGold : null,
                                ),
                                const SizedBox(width: 6),
                                const Text(
                                  '새 페이지',
                                  style: TextStyle(fontSize: 13),
                                ),
                              ],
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
  }

  void _pointerDown(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.touch) {
      _pageFingers.add(event.pointer);
      if (_pageFingers.length == 1 &&
          _canPageSwipe &&
          !c.manipulatingPointers.contains(event.pointer)) {
        _pagePointer = event.pointer;
        _pageVelocity = VelocityTracker.withKind(event.kind)
          ..addPosition(event.timeStamp, event.localPosition);
      } else {
        _pagePointer = null;
        _pageVelocity = null;
      }
    }
    if (!widget.readOnly &&
        !c.locked &&
        (c.tool != InkTool.hand || c.laser) &&
        _writingPen == null &&
        (event.kind == PointerDeviceKind.stylus ||
            event.kind == PointerDeviceKind.invertedStylus)) {
      setState(() => _writingPen = event.pointer);
      _lastTap = null;
      _lastTapAt = null;
    }
    _touch = event.kind == PointerDeviceKind.touch;
    if (_writingPen != null) return;
    if (!_touch) return;
    if (_firstFinger != null) {
      _touchMoved = true;
      _lastTap = null;
      _lastTapAt = null;
      return;
    }
    _firstFinger = event.pointer;
    _touchDown = event.localPosition;
    _touchDownAt = event.timeStamp;
    _touchMoved = false;
  }

  bool get _canPageSwipe =>
      !widget.readOnly &&
      c.tool == InkTool.hand &&
      !c.laser &&
      c.inlineText == null &&
      _zoomStart == null &&
      _writingPen == null &&
      !_pageJump &&
      transform.value.getMaxScaleOnAxis() < 1.001;

  void _finishPageSwipe(PointerEvent event, {bool cancelled = false}) {
    _pageFingers.remove(event.pointer);
    if (event.pointer != _pagePointer) return;
    _pagePointer = null;
    final tracker = _pageVelocity;
    _pageVelocity = null;
    if (cancelled || !_canPageSwipe || tracker == null || _touchDown == null)
      return;
    final delta = event.localPosition - _touchDown!;
    final velocity = tracker.getVelocity().pixelsPerSecond.dx;
    if (delta.dx.abs() < delta.dy.abs() * 1.3 ||
        delta.dx.abs() < 12 ||
        (delta.dx.abs() <= 65 &&
            (velocity.abs() <= 160 || velocity.sign != delta.dx.sign)))
      return;
    final doc = c.data.documents[widget.documentId];
    if (doc == null) return;
    final step = delta.dx < 0 ? 1 : -1;
    final index = c.pageIndex(widget.documentId) + step;
    if (index < 0 || index >= doc.pages.length) return;
    c.activate(widget.documentId);
    if (!MediaQuery.disableAnimationsOf(context)) {
      _turnDirection = step;
      _turnPage = doc.pages[index].id;
      _turn.forward(from: 0);
    }
    c.setPage(index, widget.documentId);
  }

  void _releasePen(PointerEvent event) {
    if (event.pointer == _writingPen) setState(() => _writingPen = null);
  }

  void _finishTap(PointerEvent event, {bool cancelled = false}) {
    if (_firstFinger != event.pointer) return;
    final tap =
        !cancelled &&
        !_touchMoved &&
        event.timeStamp - _touchDownAt! < kDoubleTapTimeout;
    _lastTap = tap ? _touchDown : null;
    _lastTapAt = tap ? event.timeStamp : null;
    _firstFinger = null;
  }

  void _dragZoom(Offset anchor, double distance, Size viewport) {
    final start = _zoomStart ??= transform.value.getMaxScaleOnAxis();
    final scene = _zoomScene ??= transform.toScene(anchor);
    final scale = (start * math.exp(distance / 165)).clamp(1.0, 5.0);
    transform.value = Matrix4.identity()
      ..translateByDouble(
        (anchor.dx - scene.dx * scale).clamp(viewport.width * (1 - scale), 0.0),
        (anchor.dy - scene.dy * scale).clamp(
          viewport.height * (1 - scale),
          0.0,
        ),
        0,
        1,
      )
      ..scaleByDouble(scale, scale, 1, 1);
  }

  void fitWidth() {
    if (scroll.positions.length != 1) return;
    final scrollOffset = scroll.offset;
    final top = transform.toScene(Offset.zero).dy;
    transform.value = Matrix4.identity();
    scroll.jumpTo(
      (scrollOffset + top).clamp(0.0, scroll.position.maxScrollExtent),
    );
    _saveZoom();
  }

  void _saveZoom() {
    (c.session[_zoomKey] ??= <String, dynamic>{})[widget.documentId] = transform
        .value
        .storage
        .toList();
    if (mounted) c.changed();
  }
}

class _DocumentScrollBehavior extends MaterialScrollBehavior {
  const _DocumentScrollBehavior({required this.penDown});
  final bool penDown;
  @override
  Set<PointerDeviceKind> get dragDevices => penDown
      ? const {}
      : {PointerDeviceKind.touch, PointerDeviceKind.trackpad};
}

class _DoubleTouchZoom extends OneSequenceGestureRecognizer {
  _DoubleTouchZoom() : super(supportedDevices: {PointerDeviceKind.touch});

  Offset? Function(PointerDownEvent event)? anchorFor;
  void Function(Offset anchor, double distance)? onUpdate;
  VoidCallback? onEnd;
  int? _pointer;
  Offset? _anchor;
  late Offset _down;
  bool _dragging = false;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (_pointer != null) {
      if (!_dragging) resolve(GestureDisposition.rejected);
      return;
    }
    _anchor = anchorFor?.call(event);
    if (_anchor == null) return;
    _pointer = event.pointer;
    _down = event.localPosition;
    startTrackingPointer(event.pointer, event.transform);
  }

  void consider(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    final delta = event.localPosition - _down;
    if (!_dragging && delta.distance > 5) {
      if (delta.dy.abs() < delta.dx.abs()) {
        resolve(GestureDisposition.rejected);
        return;
      }
      _dragging = true;
      resolve(GestureDisposition.accepted);
    }
    if (_dragging) onUpdate?.call(_anchor!, delta.dy);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _pointer) return;
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      if (_dragging) {
        onEnd?.call();
        _finish(event.pointer);
      } else {
        resolve(GestureDisposition.rejected);
      }
    }
  }

  void _finish(int pointer) {
    stopTrackingPointer(pointer);
    _pointer = null;
    _dragging = false;
  }

  @override
  void rejectGesture(int pointer) {
    if (pointer == _pointer) _finish(pointer);
    super.rejectGesture(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'double-touch zoom';
}

/// Owns the complete multi-touch sequence, including the final remaining
/// finger. Neither drawing nor ListView scrolling can win the same gesture.
class _DocumentNavigation extends OneSequenceGestureRecognizer {
  _DocumentNavigation() : super(supportedDevices: {PointerDeviceKind.touch});
  bool Function()? blockSingle, canNavigate, canScroll;
  bool Function(PointerDownEvent)? ignorePointer;
  void Function(Offset, Offset)? onSingleMove;
  void Function(Offset)? onSingleEnd;
  VelocityTracker? velocity;
  Offset? down;
  bool singleDragging = false;
  VoidCallback? onStart, onEnd;
  void Function(Offset, Offset, double)? onUpdate;
  final points = <int, Offset>{};
  final ignoredSingles = <int>{};
  bool navigating = false;
  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (ignorePointer?.call(event) ?? false) ignoredSingles.add(event.pointer);
    points[event.pointer] = event.localPosition;
    if (points.length == 1) {
      down = event.localPosition;
      velocity = VelocityTracker.withKind(event.kind)
        ..addPosition(event.timeStamp, event.localPosition);
      singleDragging = false;
    }
    startTrackingPointer(event.pointer, event.transform);
    if (points.length == 2 && (canNavigate?.call() ?? true)) {
      navigating = true;
      resolve(GestureDisposition.accepted);
      onStart?.call();
    }
  }

  Offset get center =>
      points.values.reduce((a, b) => a + b) / points.length.toDouble();
  double get distance => points.length < 2
      ? 0
      : (points.values.first - points.values.elementAt(1)).distance;
  @override
  void handleEvent(PointerEvent e) {
    if (!points.containsKey(e.pointer)) return;
    if (e is PointerMoveEvent) {
      if (navigating && points.length >= 2) {
        final previous = center, span = distance;
        points[e.pointer] = e.localPosition;
        onUpdate?.call(previous, center, span > 1 ? distance / span : 1);
      } else {
        if (ignoredSingles.contains(e.pointer)) return;
        final previous = points[e.pointer]!;
        points[e.pointer] = e.localPosition;
        velocity?.addPosition(e.timeStamp, e.localPosition);
        if (blockSingle?.call() ?? false) {
          resolve(GestureDisposition.accepted);
        } else if (!navigating &&
            (canScroll?.call() ?? true) &&
            (singleDragging || (e.localPosition - down!).distance > 5)) {
          singleDragging = true;
          resolve(GestureDisposition.accepted);
          onSingleMove?.call(previous, e.localPosition);
        }
      }
    }
    if (e is PointerUpEvent || e is PointerCancelEvent) {
      points.remove(e.pointer);
      ignoredSingles.remove(e.pointer);
      stopTrackingPointer(e.pointer);
      if (points.isEmpty) {
        if (navigating) {
          onEnd?.call();
        } else if (singleDragging) {
          onSingleEnd?.call(
            velocity?.getVelocity().pixelsPerSecond ?? Offset.zero,
          );
        } else {
          resolve(GestureDisposition.rejected);
        }
        singleDragging = false;
        navigating = false;
      }
    }
  }

  @override
  void rejectGesture(int pointer) {
    points.remove(pointer);
    ignoredSingles.remove(pointer);
    stopTrackingPointer(pointer);
    if (points.isEmpty && navigating) {
      navigating = false;
      onEnd?.call();
    }
    super.rejectGesture(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}
  @override
  String get debugDescription => 'document pan and zoom';
}

/// Gesture ownership stays with the navigation recognizer. InteractiveViewer
/// creates a scale recognizer even with its controls disabled, which otherwise
/// steals resize handles and one-finger scroll sequences.
class _DocumentTransform extends StatelessWidget {
  const _DocumentTransform({required this.controller, required this.child});
  final TransformationController controller;
  final Widget child;
  @override
  Widget build(BuildContext context) => ClipRect(
    child: AnimatedBuilder(
      animation: controller,
      child: child,
      builder: (context, child) => Transform(
        transform: controller.value,
        alignment: Alignment.topLeft,
        child: child,
      ),
    ),
  );
}
