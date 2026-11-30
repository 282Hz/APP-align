import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../core/ids.dart';
import '../../models/workspace.dart';
import '../../services/pdf_service.dart';
import '../../services/workspace_controller.dart';
import 'page_surface.dart';

class DocumentView extends StatefulWidget {
  final WorkspaceController controller;
  final PdfService? pdf;
  final String documentId;
  final void Function(double)? onScroll;
  final VoidCallback? onWriting;
  const DocumentView({
    super.key,
    required this.controller,
    required this.documentId,
    this.pdf,
    this.onScroll,
    this.onWriting,
  });
  @override
  State<DocumentView> createState() => _DocumentViewState();
}

class _DocumentViewState extends State<DocumentView> {
  WorkspaceController get c => widget.controller;
  late ScrollController scroll;
  final transform = TransformationController();
  Timer? saveTimer;
  double _previous = 0, renderWidth = 700;
  int _requested = -1;
  int? _focusNonce;
  double _pull = 0;
  bool _touch = false;
  @override
  void initState() {
    super.initState();
    final positions = c.session['scroll'] as Map?;
    final saved = number(positions?[widget.documentId]);
    scroll = ScrollController(initialScrollOffset: saved)..addListener(_scroll);
    final savedTransform =
        (c.session['zoom'] as Map?)?[widget.documentId] as List?;
    if (savedTransform?.length == 16)
      transform.value = Matrix4.fromList(
        savedTransform!.map((v) => (v as num).toDouble()).toList(),
      );
    _requested = c.pageIndex(widget.documentId);
  }

  void _scroll() {
    if (!scroll.hasClients) return;
    final offset = scroll.offset;
    widget.onScroll?.call(offset - _previous);
    _previous = offset;
    final doc = c.data.documents[widget.documentId];
    if (doc != null && c.activeId == widget.documentId) {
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
      if (index != c.pageIndex(widget.documentId)) {
        _requested = index;
        c.setPage(index, widget.documentId);
      }
    }
    (c.session['scroll'] ??= <String, dynamic>{})[widget.documentId] = offset;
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
    if (_requested != index) {
      _requested = index;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (scroll.hasClients)
          scroll.animateTo(
            pageOffset(index).clamp(0, scroll.position.maxScrollExtent),
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
          );
      });
    }
    return LayoutBuilder(
      builder: (context, box) {
        final margin = box.maxWidth < 500 ? 16.0 : 72.0;
        renderWidth = math.max(100, math.min(950, box.maxWidth - margin));
        final hit=c.session['focusHit'] as Map?;
      if(hit!=null&&hit['doc']==widget.documentId&&hit['nonce']!=_focusNonce){
        _focusNonce=hit['nonce'] as int;
        final target=doc.pages.indexWhere((p)=>p.id==hit['page']);
        if(target>=0)WidgetsBinding.instance.addPostFrameCallback((_){if(scroll.hasClients)scroll.animateTo((pageOffset(target)+(hit['rect'][1] as num)*renderWidth/doc.pages[target].width-box.maxHeight*.25).clamp(0,scroll.position.maxScrollExtent),duration:const Duration(milliseconds:260),curve:Curves.easeOutCubic);});
      }
      return Listener(
          onPointerDown: (e) => _touch = e.kind == PointerDeviceKind.touch,
          onPointerUp: (_) {
            if (_pull > 105 && !c.locked) {
              c.activate(widget.documentId);
              c.setPage(doc.pages.length - 1);
              c.addPage();
            }
            if (_pull != 0) setState(() => _pull = 0);
          },
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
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
            child: InteractiveViewer(
              transformationController: transform,
              panEnabled: c.tool == InkTool.hand,
              scaleEnabled: true,
              minScale: 1,
              maxScale: 5,
              onInteractionEnd: (_) {
                (c.session['zoom'] ??= <String, dynamic>{})[widget.documentId] =
                    transform.value.storage.toList();
                c.changed();
              },
              child: Stack(
                children: [
                  ScrollConfiguration(
                    behavior: const _DocumentScrollBehavior(),
                    child: ListView.builder(
                      controller: scroll,
                      physics: const BouncingScrollPhysics(
                        parent: AlwaysScrollableScrollPhysics(),
                      ),
                      padding: const EdgeInsets.only(top: 24, bottom: 180),
                      cacheExtent: 500,
                      itemCount: doc.pages.length,
                      itemBuilder: (context, i) {
                        final p = doc.pages[i];
                        return Align(
                          alignment: Alignment.topCenter,
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 24),
                            child: SizedBox(
                              width: renderWidth,
                              child: AspectRatio(
                                aspectRatio: p.displayWidth / p.displayHeight,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(
                                          alpha: .07,
                                        ),
                                        blurRadius: 12,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: ColorFiltered(
                                    colorFilter: c.settings['night'] == true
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
                                        key: ValueKey(p.id),
                                        controller: c,
                                        documentId: doc.id,
                                        pageId: p.id,
                                        pdf: widget.pdf,
                                        onWriting: widget.onWriting,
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
                  if (_pull > 20)
                    Positioned(
                      bottom: 100,
                      left: box.maxWidth * .25,
                      width: box.maxWidth * .5,
                      child: Opacity(
                        opacity: (_pull / 105).clamp(.2, 1),
                        child: Container(
                          height: 80,
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: _pull > 105
                                  ? const Color(0xffb39a1c)
                                  : Colors.blueGrey,
                            ),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Icon(
                            _pull > 105 ? Icons.add_circle_outline : Icons.add,
                            color: Colors.blueGrey,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DocumentScrollBehavior extends MaterialScrollBehavior {
  const _DocumentScrollBehavior();
  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.touch,
    PointerDeviceKind.trackpad,
  };
}
