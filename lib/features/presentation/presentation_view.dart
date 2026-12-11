import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import '../../models/workspace.dart';
import '../../services/pdf_service.dart';
import '../../services/workspace_controller.dart';
import '../../widgets/panels.dart';
import '../../widgets/metal.dart';
import '../document/page_surface.dart';

class PresentationView extends StatefulWidget {
  final WorkspaceController controller;
  final PdfService? pdf;
  final VoidCallback onExit;
  final bool previewTransition;
  const PresentationView({
    super.key,
    required this.controller,
    required this.onExit,
    this.pdf,
    this.previewTransition = false,
  });
  @override
  State<PresentationView> createState() => _PresentationViewState();
}

class _PresentationViewState extends State<PresentationView> {
  WorkspaceController get c => widget.controller;
  int index = 0, step = 0;
  int _pageDirection = 1;
  bool _initialPage = true;
  double _pageDrag = 0;
  bool chrome = true;
  double ratio = .35;
  Timer? hide, automatic;
  @override
  void initState() {
    super.initState();
    index = c.pageIndex();
    ratio = (c.session['scriptRatio'] as num?)?.toDouble() ?? .35;
    _schedule();
  }

  void _show() {
    hide?.cancel();
    setState(() => chrome = true);
    hide = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => chrome = false);
    });
  }

  void _schedule() {
    automatic?.cancel();
    final effects = c.active!.pages[index].effects;
    if (step < effects.length && effects[step].automatic)
      automatic = Timer(
        Duration(milliseconds: effects[step].milliseconds),
        next,
      );
  }

  void next() {
    setState(() {
      final page = c.active!.pages[index];
      if (step < page.effects.length) {
        step++;
      } else if (index < c.active!.pages.length - 1) {
        _pageDirection = 1;
        _initialPage = false;
        index++;
        step = 0;
        c.setPage(index);
      }
    });
    _schedule();
  }

  void previous() {
    automatic?.cancel();
    setState(() {
      if (step > 0) {
        step--;
      } else if (index > 0) {
        _pageDirection = -1;
        _initialPage = false;
        index--;
        step = c.active!.pages[index].effects.length;
        c.setPage(index);
      }
    });
  }

  @override
  void dispose() {
    hide?.cancel();
    automatic?.cancel();
    super.dispose();
  }

  Widget _slideWithTransition(String documentId, NotePage page) {
    final duration =
        MediaQuery.disableAnimationsOf(context) ||
            page.transition == PageTransition.none
        ? Duration.zero
        : Duration(milliseconds: page.transitionMilliseconds);
    final slide = RotatedBox(
      key: ValueKey(page.id),
      quarterTurns: page.quarterTurns,
      child: PageSurface(
        controller: c,
        documentId: documentId,
        pageId: page.id,
        pdf: widget.pdf,
        presenting: true,
        effectStep: step,
      ),
    );
    if (_initialPage && widget.previewTransition && duration > Duration.zero) {
      return TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: duration,
        builder: (_, value, child) =>
            _transitionEffect(page.transition, value, 1, child!),
        child: slide,
      );
    }
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: Curves.easeOutCubic,
      transitionBuilder: (child, animation) => AnimatedBuilder(
        animation: animation,
        builder: (_, child) {
          final outgoing = animation.status == AnimationStatus.reverse;
          if (outgoing &&
              const {
                PageTransition.wipe,
                PageTransition.dissolve,
              }.contains(page.transition)) {
            return child!;
          }
          return _transitionEffect(
            page.transition,
            animation.value,
            outgoing ? -_pageDirection : _pageDirection,
            child!,
          );
        },
        child: child,
      ),
      child: slide,
    );
  }

  Widget _transitionEffect(
    PageTransition kind,
    double progress,
    int direction,
    Widget child,
  ) => switch (kind) {
    PageTransition.none => child,
    PageTransition.fade => Opacity(opacity: progress, child: child),
    PageTransition.push => FractionalTranslation(
      translation: Offset(direction * (1 - progress), 0),
      child: child,
    ),
    PageTransition.wipe || PageTransition.dissolve => ClipPath(
      clipper: _TransitionClip(kind, progress, direction),
      child: child,
    ),
  };

  @override
  Widget build(BuildContext context) {
    final doc = c.active!,
        page = doc.pages[index],
        showScript = c.session['presentScript'] == true;
    Widget slide = LayoutBuilder(
      builder: (context, box) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragStart: c.laser ? null : (_) => _pageDrag = 0,
        onHorizontalDragUpdate: c.laser
            ? null
            : (event) => _pageDrag += event.primaryDelta ?? 0,
        onHorizontalDragEnd: c.laser
            ? null
            : (event) {
                final velocity = event.primaryVelocity ?? 0;
                if (_pageDrag.abs() > 65 || velocity.abs() > 160) {
                  final direction = _pageDrag.abs() > 65 ? _pageDrag : velocity;
                  direction < 0 ? next() : previous();
                  _show();
                }
              },
        onTapUp: (event) {
          if (!c.laser) {
            event.localPosition.dx < box.maxWidth * .3 ? previous() : next();
          }
          _show();
        },
        child: Center(
          child: AspectRatio(
            aspectRatio: page.displayWidth / page.displayHeight,
            child: ClipRect(child: _slideWithTransition(doc.id, page)),
          ),
        ),
      ),
    );
    Widget script = Material(
      color: Theme.of(context).colorScheme.surface,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: SelectableText(
          page.script,
          style: TextStyle(
            fontSize: [
              16.0,
              20.0,
              26.0,
            ][((c.settings['scriptTextSize'] as int?) ?? 1).clamp(0, 2)],
            height: 1.65,
          ),
        ),
      ),
    );
    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.escape) {
          widget.onExit();
          return KeyEventResult.handled;
        }
        if ([
          LogicalKeyboardKey.arrowRight,
          LogicalKeyboardKey.space,
          LogicalKeyboardKey.pageDown,
        ].contains(event.logicalKey)) {
          next();
          return KeyEventResult.handled;
        }
        if ([
          LogicalKeyboardKey.arrowLeft,
          LogicalKeyboardKey.pageUp,
        ].contains(event.logicalKey)) {
          previous();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: LayoutBuilder(
        builder: (context, box) => MouseRegion(
          onHover: (_) => _show(),
          child: Stack(
            children: [
              Positioned.fill(
                child: showScript && box.maxHeight > box.maxWidth
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: slide),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onVerticalDragUpdate: (d) {
                              setState(
                                () =>
                                    ratio = (ratio - d.delta.dy / box.maxHeight)
                                        .clamp(.2, .65),
                              );
                              c.session['scriptRatio'] = ratio;
                            },
                            child: MouseRegion(
                              cursor: SystemMouseCursors.resizeRow,
                              child: Container(
                                height: 8,
                                color: alignGold.withValues(alpha: .35),
                              ),
                            ),
                          ),
                          SizedBox(
                            height: box.maxHeight * ratio,
                            child: script,
                          ),
                        ],
                      )
                    : showScript
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!c.leftHand)
                            SizedBox(
                              width: box.maxWidth * ratio,
                              child: script,
                            ),
                          if (c.leftHand) Expanded(child: slide),
                          GestureDetector(
                            onHorizontalDragUpdate: (d) {
                              setState(
                                () => ratio =
                                    (ratio +
                                            (c.leftHand
                                                    ? -d.delta.dx
                                                    : d.delta.dx) /
                                                box.maxWidth)
                                        .clamp(.2, .65),
                              );
                              c.session['scriptRatio'] = ratio;
                            },
                            child: MouseRegion(
                              cursor: SystemMouseCursors.resizeColumn,
                              child: Container(
                                width: 8,
                                color: alignGold.withValues(alpha: .35),
                              ),
                            ),
                          ),
                          if (!c.leftHand) Expanded(child: slide),
                          if (c.leftHand)
                            SizedBox(
                              width: box.maxWidth * ratio,
                              child: script,
                            ),
                        ],
                      )
                    : slide,
              ),
              Positioned(
                bottom: showScript && box.maxHeight > box.maxWidth
                    ? box.maxHeight * ratio + 20
                    : 12,
                left: c.leftHand ? 12 : null,
                right: c.leftHand ? null : 12,
                child: AnimatedOpacity(
                  opacity: chrome ? 1 : 0,
                  duration: motion,
                  child: IgnorePointer(
                    ignoring: !chrome,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ToolButton(
                          label: '발표 종료',
                          icon: Icons.close,
                          onTap: widget.onExit,
                        ),
                        const SizedBox(width: 6),
                        ToolButton(
                          label: '레이저',
                          icon: Icons.gesture,
                          selected: c.laser,
                          onTap: () => c.state('laser', !c.laser),
                          onLongPress: () => laserSettings(context, c),
                        ),
                        const SizedBox(width: 6),
                        if (c.laser) ...[
                          for (final (style, label, icon) in const [
                            ('dot', '점', Icons.fiber_manual_record),
                            ('ring', '원', Icons.radio_button_unchecked),
                            ('tail', '궤적', Icons.gesture),
                          ])
                            Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: SizedBox(
                                width: 32,
                                height: 32,
                                child: Tooltip(
                                  message: label,
                                  child: MetalButton(
                                    label: label,
                                    selected:
                                        (c.settings['laserStyle'] ?? 'tail') ==
                                        style,
                                    onTap: () => c.setting('laserStyle', style),
                                    child: Icon(icon, size: 16),
                                  ),
                                ),
                              ),
                            ),
                        ],
                        ToolButton(
                          label: '대본',
                          icon: Icons.notes,
                          selected: showScript,
                          onTap: () => c.state('presentScript', !showScript),
                          onLongPress: () async {
                            final selection = await panel<int>(
                              context,
                              '대본 글자 크기',
                              (context) => Wrap(
                                spacing: 8,
                                children: [
                                  for (final (index, label) in [
                                    '작게',
                                    '보통',
                                    '크게',
                                  ].indexed)
                                    ChoiceChip(
                                      label: Text(label),
                                      selected:
                                          (c.settings['scriptTextSize'] ?? 1) ==
                                          index,
                                      onSelected: (_) =>
                                          Navigator.pop(context, index),
                                    ),
                                ],
                              ),
                            );
                            if (selection != null && mounted)
                              c.setting('scriptTextSize', selection);
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (chrome) ...[
                Positioned(
                  left:
                      showScript && box.maxWidth >= box.maxHeight && !c.leftHand
                      ? box.maxWidth * ratio + 16
                      : 8,
                  top:
                      (showScript && box.maxHeight > box.maxWidth
                              ? box.maxHeight * (1 - ratio)
                              : box.maxHeight) /
                          2 -
                      24,
                  child: ToolButton(
                    label: '이전',
                    icon: Icons.chevron_left,
                    onTap: previous,
                  ),
                ),
                Positioned(
                  right:
                      showScript && box.maxWidth >= box.maxHeight && c.leftHand
                      ? box.maxWidth * ratio + 16
                      : 8,
                  top:
                      (showScript && box.maxHeight > box.maxWidth
                              ? box.maxHeight * (1 - ratio)
                              : box.maxHeight) /
                          2 -
                      24,
                  child: ToolButton(
                    label: '다음',
                    icon: Icons.chevron_right,
                    onTap: next,
                  ),
                ),
              ],
              if (!chrome)
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  height: 24,
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: _show,
                    onVerticalDragStart: (_) => _show(),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> laserSettings(BuildContext context, WorkspaceController c) =>
    panel<void>(
      context,
      '레이저',
      (ctx) => Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          for (final entry in {'dot': '점', 'ring': '원', 'tail': '궤적'}.entries)
            TextButton(
              onPressed: () {
                c.setting('laserStyle', entry.key);
                Navigator.pop(ctx);
              },
              child: Text(entry.value),
            ),
        ],
      ),
    );

class _TransitionClip extends CustomClipper<Path> {
  const _TransitionClip(this.kind, this.progress, this.direction);

  final PageTransition kind;
  final double progress;
  final int direction;

  @override
  Path getClip(Size size) {
    if (kind == PageTransition.wipe) {
      final width = size.width * progress;
      return Path()..addRect(
        Rect.fromLTWH(
          direction > 0 ? 0 : size.width - width,
          0,
          width,
          size.height,
        ),
      );
    }
    final path = Path();
    const columns = 16, rows = 12, count = columns * rows;
    final width = size.width / columns, height = size.height / rows;
    for (var i = 0; i < (progress * count).round(); i++) {
      // The stride is coprime with the tile count so each tile appears once.
      final tile = (i * 53) % count;
      path.addRect(
        Rect.fromLTWH(
          (tile % columns) * width,
          (tile ~/ columns) * height,
          width,
          height,
        ),
      );
    }
    return path;
  }

  @override
  bool shouldReclip(_TransitionClip old) =>
      old.kind != kind ||
      old.progress != progress ||
      old.direction != direction;
}
