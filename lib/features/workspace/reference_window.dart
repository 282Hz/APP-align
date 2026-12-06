import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/pdf_service.dart';
import '../../services/workspace_controller.dart';
import '../document/document_view.dart';

class ReferenceWindow extends StatefulWidget {
  const ReferenceWindow({
    super.key,
    required this.viewport,
    required this.controller,
    required this.documentId,
    required this.onClose,
    this.pdf,
    this.hidden = false,
  });

  final Size viewport;
  final WorkspaceController controller;
  final String documentId;
  final PdfService? pdf;
  final VoidCallback onClose;
  final bool hidden;

  @override
  State<ReferenceWindow> createState() => _ReferenceWindowState();
}

class _ReferenceWindowState extends State<ReferenceWindow> {
  static const headerHeight = 42.0;
  Offset location = const Offset(20, 20);
  Size preferredSize = const Size(350, 460);
  bool minimized = false;

  @override
  Widget build(BuildContext context) {
    final doc = widget.controller.data.documents[widget.documentId]!;
    final available = widget.viewport;
    final width = math.min(preferredSize.width, available.width);
    final height = math.min(preferredSize.height, available.height);
    final shownHeight = minimized ? math.min(headerHeight, height) : height;
    final left = location.dx
        .clamp(0.0, math.max(0.0, available.width - width))
        .toDouble();
    final top = location.dy
        .clamp(0.0, math.max(0.0, available.height - shownHeight))
        .toDouble();
    return Positioned(
      left: left,
      top: top,
      width: width,
      height: shownHeight,
      child: Offstage(
        offstage: widget.hidden,
        child: Material(
          color: Theme.of(context).colorScheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Positioned(
                top: headerHeight,
                left: 0,
                right: 0,
                height: math.max(0, height - headerHeight),
                child: Offstage(
                  offstage: minimized,
                  child: DocumentView(
                    controller: widget.controller,
                    pdf: widget.pdf,
                    documentId: widget.documentId,
                    readOnly: true,
                  ),
                ),
              ),
              Positioned(
                left: 0,
                top: 0,
                right: 0,
                height: headerHeight,
                child: Row(
                  children: [
                    Expanded(
                      child: LongPressDraggable<String>(
                        data: 'reference:${widget.documentId}',
                        feedback: Material(
                          color: Theme.of(context).colorScheme.surface,
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Text(doc.title),
                          ),
                        ),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onPanUpdate: (event) => setState(
                            () => location = Offset(
                              (left + event.delta.dx).clamp(
                                0.0,
                                math.max(0.0, available.width - width),
                              ),
                              (top + event.delta.dy).clamp(
                                0.0,
                                math.max(0.0, available.height - shownHeight),
                              ),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.only(left: 10),
                            child: Text(
                              doc.title,
                              key: const Key('reference-title'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: minimized ? '참고창 복원' : '참고창 최소화',
                      onPressed: () => setState(() => minimized = !minimized),
                      icon: Icon(
                        minimized ? Icons.open_in_full : Icons.remove,
                        size: 17,
                      ),
                    ),
                    IconButton(
                      tooltip: '참고창 닫기',
                      onPressed: widget.onClose,
                      icon: const Icon(Icons.close, size: 18),
                    ),
                  ],
                ),
              ),
              if (!minimized)
                Positioned(
                  bottom: 0,
                  right: 0,
                  width: 30,
                  height: 30,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.resizeDownRight,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanUpdate: (event) => setState(() {
                        final maxWidth = math.max(1.0, available.width - left);
                        final maxHeight = math.max(1.0, available.height - top);
                        preferredSize = Size(
                          (width + event.delta.dx).clamp(
                            math.min(190.0, maxWidth),
                            maxWidth,
                          ),
                          (height + event.delta.dy).clamp(
                            math.min(140.0, maxHeight),
                            maxHeight,
                          ),
                        );
                      }),
                      child: const Icon(Icons.drag_handle, size: 17),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
