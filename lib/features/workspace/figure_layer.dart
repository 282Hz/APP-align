import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../models/workspace.dart';
import '../../services/pdf_service.dart';
import '../../services/workspace_controller.dart';
import '../../widgets/panels.dart';

class FigureDrag {
  final String windowId, asset;
  final int index;
  const FigureDrag(this.windowId, this.asset, this.index);
}

class FigureLayer extends StatelessWidget {
  final WorkspaceController controller;
  final PdfService? pdf;
  const FigureLayer({super.key, required this.controller, this.pdf});
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => Stack(
      clipBehavior: Clip.none,
      children: [
        for (final f in controller.data.figures)
          _Figure(
            key: ValueKey(f.id),
            figure: f,
            controller: controller,
            pdf: pdf,
            bounds: box.biggest,
          ),
      ],
    ),
  );
}

class _Figure extends StatefulWidget {
  final FigureWindow figure;
  final WorkspaceController controller;
  final PdfService? pdf;
  final Size bounds;
  const _Figure({
    super.key,
    required this.figure,
    required this.controller,
    required this.bounds,
    this.pdf,
  });
  @override
  State<_Figure> createState() => _FigureState();
}

class _FigureState extends State<_Figure> {
  FigureWindow get f => widget.figure;
  WorkspaceController get c => widget.controller;
  bool handles = false, accepted = false;
  Timer? timer;
  void show() {
    timer?.cancel();
    setState(() => handles = true);
    timer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => handles = false);
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (f.assets.isEmpty) return const SizedBox.shrink();
    f.selected = f.selected.clamp(0, f.assets.length - 1);
    final width =
        (f.minimized
                ? 56.0
                : f.width.clamp(80.0, math.max(80.0, widget.bounds.width - 12)))
            .toDouble();
    final height =
        (f.minimized
                ? 56.0
                : f.height.clamp(
                    70.0,
                    math.max(70.0, widget.bounds.height - 12),
                  ))
            .toDouble();
    return Positioned(
      left: f.x.clamp(0, math.max(0, widget.bounds.width - width)),
      top: f.y.clamp(0, math.max(0, widget.bounds.height - height)),
      width: width,
      height: height,
      child: DragTarget<FigureDrag>(
        onWillAcceptWithDetails: (d) => d.data.windowId != f.id,
        onAcceptWithDetails: (d) {
          final from = c.data.figures
              .where((w) => w.id == d.data.windowId)
              .firstOrNull;
          if (from == null) return;
          final index = from.assets.indexOf(d.data.asset);
          if (index < 0) return;
          from.assets.removeAt(index);
          f.assets.add(d.data.asset);
          f.selected = f.assets.length - 1;
          if (from.assets.isEmpty)
            c.data.figures.remove(from);
          else
            from.selected = from.selected.clamp(0, from.assets.length - 1);
          c.changed();
          show();
        },
        builder: (context, candidates, rejected) => GestureDetector(
          onLongPress: show,
          onPanStart: (_) => show(),
          onPanUpdate: (d) {
            f.x = (f.x + d.delta.dx).clamp(
              0,
              math.max(0, widget.bounds.width - width),
            );
            f.y = (f.y + d.delta.dy).clamp(
              0,
              math.max(0, widget.bounds.height - height),
            );
            c.changed();
          },
          child: Container(
            decoration: BoxDecoration(
              border: handles || candidates.isNotEmpty
                  ? Border.all(color: photoYellow, width: 1.5)
                  : null,
            ),
            child: Stack(
              children: [
                Positioned.fill(
                  child: f.minimized
                      ? ToolButton(
                          label: 'Figure 복원',
                          icon: Icons.picture_in_picture_alt,
                          onTap: () {
                            f.minimized = false;
                            c.changed();
                          },
                        )
                      : GestureDetector(
                          onHorizontalDragEnd: (d) {
                            if (d.primaryVelocity == null) return;
                            f.selected =
                                (f.selected +
                                    (d.primaryVelocity! < 0 ? 1 : -1)) %
                                f.assets.length;
                            c.changed();
                          },
                          child: widget.pdf == null
                              ? const SizedBox.shrink()
                              : Image.file(
                                  widget.pdf!.asset(f.assets[f.selected]),
                                  fit: BoxFit.contain,
                                  gaplessPlayback: true,
                                ),
                        ),
                ),
                if (handles && !f.minimized) ...[
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: Material(
                      color: Theme.of(context).colorScheme.surface
                          .withValues(alpha: .92),
                      borderRadius: BorderRadius.circular(10),
                      child: Row(
                        children: [
                          Expanded(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (var i = 0; i < f.assets.length; i++)
                                    LongPressDraggable<FigureDrag>(
                                      data: FigureDrag(f.id, f.assets[i], i),
                                      feedback: Material(
                                        color: photoYellow,
                                        child: Padding(
                                          padding: const EdgeInsets.all(12),
                                          child: Text('${i + 1}'),
                                        ),
                                      ),
                                      onDraggableCanceled: (velocity, offset) {
                                        final asset = f.assets[i];
                                        if (f.assets.length <= 1) return;
                                        f.assets.removeAt(i);
                                        f.selected = f.selected.clamp(
                                          0,
                                          f.assets.length - 1,
                                        );
                                        c.data.figures.add(
                                          FigureWindow(
                                            assets: [asset],
                                            x: (f.x + 45).clamp(
                                              0,
                                              widget.bounds.width - 80,
                                            ),
                                            y: (f.y + 45).clamp(
                                              0,
                                              widget.bounds.height - 80,
                                            ),
                                            width: f.width,
                                            height: f.height,
                                          ),
                                        );
                                        c.changed();
                                      },
                                      child: ToolButton(
                                        label: 'Figure ${i + 1}',
                                        icon: Icons.circle,
                                        size: 40,
                                        selected: i == f.selected,
                                        onTap: () {
                                          f.selected = i;
                                          c.changed();
                                        },
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: '최소화',
                            onPressed: () {
                              f.minimized = true;
                              c.changed();
                            },
                            icon: const Icon(Icons.remove, size: 18),
                          ),
                          IconButton(
                            tooltip: '닫기',
                            onPressed: () {
                              c.data.figures.remove(f);
                              c.changed();
                            },
                            icon: const Icon(Icons.close, size: 18),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: GestureDetector(
                      onPanUpdate: (d) {
                        f.width = (f.width + d.delta.dx).clamp(
                          90,
                          widget.bounds.width,
                        );
                        f.height = (f.height + d.delta.dy).clamp(
                          70,
                          widget.bounds.height,
                        );
                        c.changed();
                      },
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: photoYellow.withValues(alpha: .8),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.open_in_full, size: 18),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
