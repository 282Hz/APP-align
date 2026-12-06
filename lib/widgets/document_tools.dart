import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'picker_strip_motion.dart';

const documentToolGroups = <(String, String)>[
  ('move', '이동'),
  ('text', '글자'),
  ('ink', '필기'),
  ('insert', '삽입'),
  ('edit', '편집'),
  ('view', '보기'),
];

extension DocumentToolPalette on BuildContext {
  bool get toolDark => Theme.of(this).brightness == Brightness.dark;
  Color get toolBackground =>
      toolDark ? const Color(0xff111214) : const Color(0xfff6f2e9);
  Color get toolSurface =>
      toolDark ? const Color(0xff1c1e21) : const Color(0xfffdf9f0);
  Color get toolStrip =>
      toolDark ? const Color(0xff191c1e) : const Color(0xffeee9de);
  Color get toolLine =>
      toolDark ? const Color(0xff303438) : const Color(0xffd9d0c1);
  Color get toolAccent =>
      toolDark ? const Color(0xffc9dec7) : const Color(0xff405c42);
  Color get toolMuted =>
      toolDark ? const Color(0xff90979d) : const Color(0xff686359);
}

class DocumentToolChoice {
  const DocumentToolChoice(
    this.id,
    this.label,
    this.icon,
    this.action, {
    this.selected = false,
    this.glyph,
  });
  final String id, label;
  final IconData? icon;
  final VoidCallback? action;
  final bool selected;
  final String? glyph;

  Widget face(
    BuildContext context, {
    required bool group,
    bool preview = false,
  }) {
    final ink = context.toolAccent;
    final radius = BorderRadius.circular(8);
    final face = Container(
      alignment: Alignment.center,
      padding: EdgeInsets.symmetric(horizontal: group ? 5 : 2, vertical: 3),
      decoration: BoxDecoration(
        color: ink.withValues(
          alpha: selected
              ? (context.toolDark ? .13 : .16)
              : group && !context.toolDark
              ? .07
              : 0,
        ),
        borderRadius: radius,
        border: Border.all(
          width: group ? 2 : 1,
          color: selected
              ? ink
              : group && !context.toolDark
              ? ink.withValues(alpha: .44)
              : context.toolLine,
        ),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) Icon(icon, size: 13, color: ink),
            if (glyph != null)
              Text(glyph!, style: TextStyle(fontSize: 12, color: ink)),
            Text(
              label,
              maxLines: 1,
              style: TextStyle(
                color: ink,
                fontSize: 12,
                height: 1.1,
                fontWeight: group ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
    if (preview) return Opacity(opacity: action == null ? .32 : 1, child: face);
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        selected: selected,
        enabled: action != null,
        label: label,
        child: InkWell(
          key: ValueKey('tool-$id'),
          borderRadius: radius,
          onTap: action,
          child: ExcludeSemantics(
            child: Opacity(opacity: action == null ? .32 : 1, child: face),
          ),
        ),
      ),
    );
  }
}

class ToolFilter extends StatelessWidget {
  const ToolFilter({
    super.key,
    required this.label,
    required this.icon,
    this.onTap,
    this.selected = false,
    this.tint,
    this.onLongPress,
  });
  final String label;
  final IconData icon;
  final VoidCallback? onTap, onLongPress;
  final bool selected;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final accent = context.toolAccent;
    final foreground = selected
        ? (accent.computeLuminance() > .29
              ? const Color(0xff111214)
              : const Color(0xfffcfaf3))
        : context.toolMuted;
    final radius = BorderRadius.circular(20);
    return Semantics(
      button: true,
      selected: selected,
      enabled: onTap != null,
      child: Opacity(
        opacity: onTap == null ? .32 : 1,
        child: Material(
          color: selected ? accent : context.toolStrip,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(
              color: selected ? const Color(0xff71866d) : context.toolLine,
            ),
          ),
          child: InkWell(
            borderRadius: radius,
            onTap: onTap,
            onLongPress: onLongPress,
            child: Container(
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 13, color: tint ?? foreground),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: foreground,
                        fontSize: 12,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Widget toolPanelGrip(BuildContext context) => Container(
  width: 28,
  height: 3,
  decoration: BoxDecoration(
    color: context.toolMuted.withValues(alpha: .6),
    borderRadius: BorderRadius.circular(4),
  ),
);

class DocumentToolStrip extends StatefulWidget {
  const DocumentToolStrip({
    super.key,
    required this.groups,
    required this.group,
    required this.axis,
    required this.onBrowse,
    this.selected,
  });
  final Map<String, List<DocumentToolChoice>> groups;
  final String group;
  final String? selected;
  final Axis axis;
  final ValueChanged<String> onBrowse;

  @override
  State<DocumentToolStrip> createState() => _DocumentToolStripState();
}

class _DocumentToolStripState extends State<DocumentToolStrip>
    with TickerProviderStateMixin {
  late final _motion = PickerStripMotion(this);
  late final _settle = AnimationController(
    vsync: this,
    duration: PickerStripMotion.duration,
  );
  final _positions = <(Axis, String), double>{};
  double _offset = 0, _extent = 1, _cell = 72;
  int _revealVersion = 0;
  bool _turning = false;
  bool _pointerCancelled = false;
  double? _arrivalEdge;

  List<String> get _groups => widget.groups.keys.toList();
  bool get _vertical => widget.axis == Axis.vertical;
  Offset _translation(double distance) =>
      _vertical ? Offset(0, distance) : Offset(distance, 0);
  double _endOf(String group) =>
      math.max(0, widget.groups[group]!.length * (_cell + 6) - _extent);

  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(DocumentToolStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.axis != widget.axis || oldWidget.group != widget.group) {
      if (_motion.scroll.hasClients)
        _positions[(oldWidget.axis, oldWidget.group)] = _motion.scroll.offset;
      _motion.stop();
      _offset = 0;
      _reveal(
        restore: true,
        edge: oldWidget.axis == widget.axis ? _arrivalEdge : null,
      );
      _arrivalEdge = null;
    } else if (widget.selected != oldWidget.selected) {
      _reveal();
    }
  }

  void _reveal({bool restore = false, double? edge}) {
    final request = ++_revealVersion;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || request != _revealVersion || !_motion.scroll.hasClients)
        return;
      final position = _motion.scroll.position;
      final active = widget.groups[widget.group]!.indexWhere(
        (item) => item.id == widget.selected,
      );
      final destination =
          edge ??
          (active >= 0
              ? active * (_cell + 6) +
                    _cell / 2 -
                    position.viewportDimension / 2
              : restore
              ? _positions[(widget.axis, widget.group)] ?? 0
              : position.pixels);
      _motion.reveal(
        destination,
        animate:
            edge == null &&
            !restore &&
            !MediaQuery.disableAnimationsOf(context),
      );
    });
  }

  void _drag(DragUpdateDetails details) {
    if (_turning) return;
    var delta = details.primaryDelta ?? 0;
    var next = _offset;
    if (next != 0 && delta.sign != next.sign && delta.abs() >= next.abs()) {
      delta += next;
      next = 0;
    }
    if (next == 0) delta = _motion.drag(delta);
    setState(() => _offset = (next + delta).clamp(-_extent, _extent));
  }

  Future<void> _finish(double velocity, {bool cancelled = false}) async {
    if (_turning) return;
    if (_offset == 0) {
      if (!cancelled) await _motion.coast(velocity);
      return;
    }
    final originalGroup = widget.group;
    final originalAxis = widget.axis;
    final step = _offset < 0 ? 1 : -1;
    final groups = _groups;
    final next =
        groups[(groups.indexOf(originalGroup) + step + groups.length) %
            groups.length];
    final turn =
        !cancelled &&
        (_offset.abs() > _extent * .22 ||
            velocity.abs() > 420 && velocity.sign == _offset.sign);
    final start = _offset;
    final target = turn ? -step * _extent : 0.0;
    _turning = true;
    ++_revealVersion;
    void tick() => setState(
      () => _offset =
          start +
          (target - start) * PickerStripMotion.curve.transform(_settle.value),
    );
    try {
      if (!MediaQuery.disableAnimationsOf(context)) {
        _settle.addListener(tick);
        await _settle.forward(from: 0).orCancel;
      }
      if (!mounted) return;
      if (turn &&
          originalGroup == widget.group &&
          originalAxis == widget.axis) {
        final edge = step < 0 ? _endOf(next) : 0.0;
        final previous = _motion.scroll;
        if (previous.hasClients)
          _positions[(originalAxis, originalGroup)] = previous.offset;
        _motion.scroll = ScrollController(
          initialScrollOffset: edge,
          keepScrollOffset: false,
        );
        WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
        _arrivalEdge = edge;
        widget.onBrowse(next);
      }
      setState(() => _offset = 0);
    } on TickerCanceled {
      // The document was closed while the strip was settling.
    } finally {
      _settle.removeListener(tick);
      _turning = false;
    }
  }

  Widget _page(String group, {bool preview = false, bool atEnd = false}) {
    final entries = widget.groups[group]!;
    final row = Flex(
      direction: widget.axis,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var index = 0; index < entries.length; index++)
          Padding(
            padding: _vertical
                ? const EdgeInsets.only(bottom: 6)
                : const EdgeInsets.only(right: 6),
            child: SizedBox(
              width: _vertical ? null : _cell,
              height: _vertical ? _cell : null,
              child: entries[index].face(
                context,
                group: index == 0,
                preview: preview,
              ),
            ),
          ),
      ],
    );
    if (!preview) {
      return _ToolEdgeFade(
        axis: widget.axis,
        child: SingleChildScrollView(
          key: ValueKey(widget.axis),
          controller: _motion.scroll,
          scrollDirection: widget.axis,
          physics: PickerStripMotion.physics,
          child: row,
        ),
      );
    }
    return ClipRect(
      child: OverflowBox(
        alignment: Alignment.topLeft,
        maxWidth: _vertical ? null : double.infinity,
        maxHeight: _vertical ? double.infinity : null,
        minWidth: 0,
        minHeight: 0,
        child: Transform.translate(
          offset: _translation(atEnd ? -_endOf(group) : 0),
          child: row,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      _extent = _vertical ? box.maxHeight : box.maxWidth;
      _cell = _vertical ? 42 : (_extent / 3.5).clamp(72.0, 104.0);
      final groups = _groups;
      final index = groups.indexOf(widget.group);
      void start(DragStartDetails _) {
        if (!_turning) _motion.stop();
      }

      void end(DragEndDetails details) =>
          _finish(details.primaryVelocity ?? 0, cancelled: _pointerCancelled);
      void cancel() => _finish(0, cancelled: true);
      return Listener(
        onPointerDown: (_) => _pointerCancelled = false,
        onPointerCancel: (_) => _pointerCancelled = true,
        child: GestureDetector(
          key: const ValueKey('main-tools'),
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onHorizontalDragStart: _vertical ? null : start,
          onVerticalDragStart: _vertical ? start : null,
          onHorizontalDragUpdate: _vertical ? null : _drag,
          onVerticalDragUpdate: _vertical ? _drag : null,
          onHorizontalDragEnd: _vertical ? null : end,
          onVerticalDragEnd: _vertical ? end : null,
          onHorizontalDragCancel: _vertical ? null : cancel,
          onVerticalDragCancel: _vertical ? cancel : null,
          child: ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_offset != 0)
                  Transform.translate(
                    offset: _translation(_offset - _offset.sign * _extent),
                    child: IgnorePointer(
                      child: ExcludeSemantics(
                        child: _page(
                          groups[(index +
                                  (_offset < 0 ? 1 : -1) +
                                  groups.length) %
                              groups.length],
                          preview: true,
                          atEnd: _offset > 0,
                        ),
                      ),
                    ),
                  ),
                Transform.translate(
                  offset: _translation(_offset),
                  child: IgnorePointer(
                    ignoring: _turning,
                    child: _page(widget.group),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  @override
  void dispose() {
    _settle.dispose();
    _motion.dispose();
    super.dispose();
  }
}

class _ToolEdgeFade extends StatefulWidget {
  const _ToolEdgeFade({required this.axis, required this.child});
  final Axis axis;
  final Widget child;

  @override
  State<_ToolEdgeFade> createState() => _ToolEdgeFadeState();
}

class _ToolEdgeFadeState extends State<_ToolEdgeFade> {
  double _before = 0, _after = 0;
  bool _update(ScrollMetrics metrics) {
    if (metrics.axis != widget.axis) return false;
    final before = (metrics.extentBefore / 20).clamp(0.0, 1.0);
    final after = (metrics.extentAfter / 20).clamp(0.0, 1.0);
    if (before != _before || after != _after)
      setState(() {
        _before = before;
        _after = after;
      });
    return false;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (event) => _update(event.metrics),
        child: NotificationListener<ScrollNotification>(
          onNotification: (event) => _update(event.metrics),
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) => LinearGradient(
              begin: widget.axis == Axis.horizontal
                  ? Alignment.centerLeft
                  : Alignment.topCenter,
              end: widget.axis == Axis.horizontal
                  ? Alignment.centerRight
                  : Alignment.bottomCenter,
              stops: const [0, .045, .955, 1],
              colors: [
                Colors.white.withValues(alpha: 1 - _before),
                Colors.white,
                Colors.white,
                Colors.white.withValues(alpha: 1 - _after),
              ],
            ).createShader(rect),
            child: widget.child,
          ),
        ),
      );
}

class DocumentToolGrid extends StatelessWidget {
  const DocumentToolGrid({
    super.key,
    required this.groups,
    required this.columns,
    required this.scroll,
  });
  final Map<String, List<DocumentToolChoice>> groups;
  final int columns;
  final ScrollController scroll;

  Widget _group(BuildContext context, List<DocumentToolChoice> entries) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: LayoutBuilder(
          builder: (context, box) => Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: (box.maxWidth - 18) / 4,
                height: 36,
                child: entries.first.face(context, group: true),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, area) {
                    final width =
                        ((area.maxWidth - 12) / 3 * 1000).floorToDouble() /
                        1000;
                    return Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final item in entries.skip(1))
                          SizedBox(
                            width: width.toDouble(),
                            height: 36,
                            child: item.face(context, group: false),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final entries = groups.values.toList();
    return SingleChildScrollView(
      controller: scroll,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: [
          for (var index = 0; index < entries.length; index += columns)
            if (columns == 1)
              _group(context, entries[index])
            else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _group(context, entries[index])),
                  const SizedBox(width: 16),
                  Expanded(
                    child: index + 1 < entries.length
                        ? _group(context, entries[index + 1])
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
        ],
      ),
    );
  }
}

/// Shared by the tool selector and the document's page manager.
class DocumentToolPanel extends StatefulWidget {
  const DocumentToolPanel({
    super.key,
    required this.side,
    required this.left,
    required this.expanded,
    required this.onResize,
    required this.onClose,
    required this.scroll,
    required this.child,
    this.filters,
    this.dragging,
  });
  final bool side, left, expanded;
  final ValueChanged<bool> onResize;
  final VoidCallback onClose;
  final ScrollController scroll;
  final Widget child;
  final Widget? filters;
  final ValueNotifier<bool>? dragging;

  @override
  State<DocumentToolPanel> createState() => _DocumentToolPanelState();
}

class _DocumentToolPanelState extends State<DocumentToolPanel> {
  Offset? _down;
  int? _pointer;
  bool _atTop = false, _atBottom = false, _hadObjectDrag = false;
  double? _dragHeight;
  double _distance = 0;

  bool get _dragging => widget.dragging?.value ?? false;

  @override
  void initState() {
    super.initState();
    widget.dragging?.addListener(_recordObjectDrag);
  }

  @override
  void dispose() {
    widget.dragging?.removeListener(_recordObjectDrag);
    super.dispose();
  }

  void _recordObjectDrag() {
    if (_dragging) _hadObjectDrag = true;
  }

  void _contentDown(PointerDownEvent event) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    _down = event.position;
    _hadObjectDrag = _dragging;
    final position = widget.scroll.hasClients ? widget.scroll.position : null;
    _atTop = (position?.extentBefore ?? 0) <= .5;
    _atBottom = (position?.extentAfter ?? 0) <= .5;
  }

  void _contentUp(PointerUpEvent event) {
    if (_pointer != event.pointer) return;
    _pointer = null;
    if (_dragging || _hadObjectDrag || _down == null) return;
    final delta = event.position - _down!;
    if (delta.dy.abs() < 48 || delta.dy.abs() < delta.dx.abs() * 1.3) return;
    if (delta.dy < 0 && _atBottom && !widget.expanded) widget.onResize(true);
    if (delta.dy > 0 && _atTop) _shrink();
  }

  void _shrink() {
    if (widget.expanded) {
      widget.onResize(false);
    } else {
      widget.onClose();
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final row = ((box.maxWidth - 50) / 7).clamp(32.0, 44.0);
      final normal = widget.side
          ? box.maxHeight
          : ((row * 6 + 108).clamp(0.0, box.maxHeight * .8) +
                    22 +
                    (widget.filters == null ? 0 : 42))
                .clamp(0.0, box.maxHeight);
      final height = _dragHeight ?? (widget.expanded ? box.maxHeight : normal);
      final width = widget.side && !widget.expanded
          ? math.min(
              box.maxWidth,
              math.max(280, math.min(640, box.maxWidth * .58)),
            )
          : box.maxWidth;
      final duration =
          _dragHeight != null || MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : PickerStripMotion.duration;
      return Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              excludeFromSemantics: true,
              onVerticalDragStart: (_) => _distance = 0,
              onVerticalDragUpdate: (event) => _distance += event.delta.dy,
              onVerticalDragEnd: (_) {
                if (_dragging ||
                    widget.side ||
                    widget.expanded ||
                    _distance.abs() < 32)
                  return;
                _distance < 0 ? widget.onResize(true) : widget.onClose();
              },
              child: ModalBarrier(
                color:
                    Theme.of(context).bottomSheetTheme.modalBarrierColor ??
                    Colors.black54,
                dismissible: true,
                semanticsLabel: '선택창 닫기',
                onDismiss: widget.onClose,
              ),
            ),
          ),
          Align(
            alignment: widget.side && widget.left
                ? Alignment.bottomLeft
                : widget.side
                ? Alignment.bottomRight
                : Alignment.bottomCenter,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 1, end: 0),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : PickerStripMotion.duration,
              curve: PickerStripMotion.curve,
              builder: (context, position, child) => FractionalTranslation(
                translation: widget.side
                    ? Offset((widget.left ? -1 : 1) * position, 0)
                    : Offset(0, position),
                child: child,
              ),
              child: AnimatedContainer(
                duration: duration,
                curve: PickerStripMotion.curve,
                width: width.toDouble(),
                height: height.clamp(0.0, box.maxHeight).toDouble(),
                child: Column(
                  children: [
                    if (widget.filters != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                        child: widget.filters,
                      ),
                    Expanded(
                      child: Material(
                        key: const ValueKey('big-b'),
                        color: context.toolStrip,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(24),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: TextFieldTapRegion(
                          child: Column(
                            children: [
                              Semantics(
                                button: true,
                                child: Tooltip(
                                  message: widget.expanded
                                      ? '선택창 축소'
                                      : '선택창 확대',
                                  child: GestureDetector(
                                    key: const ValueKey('b-panel-grip'),
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () {
                                      if (!_dragging)
                                        widget.onResize(!widget.expanded);
                                    },
                                    onVerticalDragStart: (_) => setState(() {
                                      _distance = 0;
                                      _dragHeight = height;
                                    }),
                                    onVerticalDragUpdate: (event) =>
                                        setState(() {
                                          _distance += event.delta.dy;
                                          _dragHeight =
                                              (_dragHeight! - event.delta.dy)
                                                  .clamp(normal, box.maxHeight);
                                        }),
                                    onVerticalDragCancel: () =>
                                        setState(() => _dragHeight = null),
                                    onVerticalDragEnd: (event) {
                                      setState(() => _dragHeight = null);
                                      if (_dragging) return;
                                      final velocity =
                                          event.primaryVelocity ?? 0;
                                      if (_distance > 32 || velocity > 400) {
                                        _shrink();
                                      } else if (_distance < -32 ||
                                          velocity < -400) {
                                        widget.onResize(true);
                                      }
                                    },
                                    child: SizedBox(
                                      height: 22,
                                      width: double.infinity,
                                      child: Center(
                                        child: toolPanelGrip(context),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Listener(
                                  onPointerDown: _contentDown,
                                  onPointerUp: _contentUp,
                                  onPointerCancel: (event) {
                                    if (event.pointer == _pointer)
                                      _pointer = null;
                                  },
                                  child: widget.child,
                                ),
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
        ],
      );
    },
  );
}
