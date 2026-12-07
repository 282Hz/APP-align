import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/theme.dart';

/// The same machined face is used by the dock, special tabs and property rows.
class MetalButton extends StatefulWidget {
  const MetalButton({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.selected = false,
    this.label,
    this.radius = 7,
  });
  final Widget child;
  final VoidCallback? onTap, onLongPress;
  final bool selected;
  final String? label;
  final double radius;
  @override
  State<MetalButton> createState() => _MetalButtonState();
}

class _MetalButtonState extends State<MetalButton> {
  bool down = false;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final gold = widget.selected;
    final top = gold
        ? (dark ? const Color(0xff9f8a50) : const Color(0xffeee3c5))
        : dark
        ? const Color(0xff454c53)
        : const Color(0xfffcfdfe);
    final bottom = gold
        ? (dark ? const Color(0xff635333) : const Color(0xffd8c593))
        : dark
        ? const Color(0xff292f35)
        : const Color(0xffdfe4e8);
    final radius = BorderRadius.circular(widget.radius);
    return Semantics(
      button: true,
      selected: gold,
      enabled: widget.onTap != null,
      label: widget.label,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: down ? [bottom, top] : [top, bottom],
          ),
          border: Border.all(
            color: gold ? alignGold : Theme.of(context).colorScheme.outline,
            width: gold ? 1.4 : .8,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            borderRadius: radius,
            onTap: widget.onTap == null
                ? null
                : () => MetalConnections.activate(context, widget.onTap!),
            onLongPress: widget.onLongPress,
            onHighlightChanged: (value) {
              if (mounted) setState(() => down = value);
            },
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border(
                  top: BorderSide(
                    color: Colors.white.withValues(alpha: dark ? .22 : .8),
                  ),
                ),
              ),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

/// The upper and lower selected faces meet the same rail. A single metallic
/// glint travels through it after a selection; it never loops while idle.
class MetalRail extends StatefulWidget {
  const MetalRail({
    super.key,
    required this.token,
    required this.parentX,
    required this.childX,
    this.parentId,
    this.childId,
  });
  final Object token;
  final double parentX, childX;
  final String? parentId, childId;
  @override
  State<MetalRail> createState() => _MetalRailState();
}

class _MetalRailState extends State<MetalRail>
    with SingleTickerProviderStateMixin {
  late final animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 480),
  );
  @override
  void didUpdateWidget(MetalRail old) {
    super.didUpdateWidget(old);
    if (old.token != widget.token && !MediaQuery.disableAnimationsOf(context))
      animation.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final scope = MetalConnections.of(context);
    double x(String? id, double fallback) {
      final rect = id == null ? null : scope?.rect(id);
      final box = context.findRenderObject();
      if (rect == null || box is! RenderBox) return fallback;
      return box.globalToLocal(rect.center).dx;
    }

    return SizedBox(
      height: 4,
      child: CustomPaint(
        painter: _RailPainter(
          animation,
          () => x(widget.parentId, widget.parentX),
          () => x(widget.childId, widget.childX),
          scope?.scrollTick,
        ),
      ),
    );
  }

  @override
  void dispose() {
    animation.dispose();
    super.dispose();
  }
}

class _RailPainter extends CustomPainter {
  _RailPainter(this.animation, this.parentX, this.childX, Listenable? scroll)
    : super(repaint: Listenable.merge([animation, if (scroll != null) scroll]));
  final Animation<double> animation;
  final double Function() parentX, childX;
  @override
  void paint(Canvas canvas, Size size) {
    final p = parentX().clamp(0.0, size.width),
        c = childX().clamp(0.0, size.width);
    canvas.drawLine(
      Offset(0, 2),
      Offset(size.width, 2),
      Paint()
        ..color = alignGold.withValues(alpha: .6)
        ..strokeWidth = 1.6,
    );
    for (final x in [p, c]) {
      canvas.drawPath(
        Path()
          ..moveTo(x - 5, 2)
          ..lineTo(x - 1, 0)
          ..lineTo(x + 1, 0)
          ..lineTo(x + 5, 2)
          ..lineTo(x + 1, 4)
          ..lineTo(x - 1, 4)
          ..close(),
        Paint()..color = alignGold,
      );
    }
    canvas.drawLine(
      Offset(math.min(p, c), 2),
      Offset(math.max(p, c), 2),
      Paint()
        ..color = alignGold
        ..strokeWidth = 2.4,
    );
    if (animation.value > 0 && animation.value < 1) {
      final x = p + (c - p) * Curves.easeOutCubic.transform(animation.value);
      for (var i = 0; i < 5; i++) {
        canvas.drawCircle(
          Offset(x - i * 2, 2),
          (1.4 - i * .2),
          Paint()
            ..color = const Color(0xffffefbf)
                .withValues(alpha: (1 - animation.value) * (1 - i / 5)),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_RailPainter old) => true;
}

/// Matches the application's shipped Android launcher artwork.
class AlignLogo extends StatelessWidget {
  const AlignLogo({super.key});
  @override
  Widget build(BuildContext context) =>
      const CustomPaint(size: Size.square(27), painter: _LogoPainter());
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter();
  @override
  void paint(Canvas c, Size s) {
    c.save();
    c.scale(s.width / 108, s.height / 108);
    c.drawRect(
      const Rect.fromLTRB(20, 20, 88, 88),
      Paint()..color = photoYellow,
    );
    final p = Path()
      ..moveTo(35, 73)
      ..lineTo(54, 34)
      ..lineTo(73, 73)
      ..moveTo(43, 58)
      ..lineTo(65, 58)
      ..moveTo(8, 24)
      ..lineTo(24, 24)
      ..lineTo(24, 8)
      ..moveTo(84, 8)
      ..lineTo(84, 24)
      ..lineTo(100, 24)
      ..moveTo(8, 84)
      ..lineTo(24, 84)
      ..lineTo(24, 100)
      ..moveTo(84, 100)
      ..lineTo(84, 84)
      ..lineTo(100, 84);
    c.drawPath(
      p,
      Paint()
        ..color = graphite
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5,
    );
    c.drawPath(
      Path()
        ..moveTo(54, 7)
        ..lineTo(54, 22)
        ..moveTo(54, 86)
        ..lineTo(54, 101)
        ..moveTo(7, 54)
        ..lineTo(22, 54)
        ..moveTo(86, 54)
        ..lineTo(101, 54),
      Paint()
        ..color = const Color(0xff76bfd8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    c.restore();
  }

  @override
  bool shouldRepaint(_LogoPainter old) => false;
}

class MetalConnections extends StatefulWidget {
  const MetalConnections({super.key, required this.child});
  final Widget child;
  static MetalConnectionsState? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ConnectionScope>()?.state;
  static void activate(
    BuildContext context,
    VoidCallback action, {
    String target = 'panel',
  }) {
    final scope = of(context), box = context.findRenderObject();
    final source = box is RenderBox && box.hasSize
        ? box.localToGlobal(box.size.center(Offset.zero))
        : null;
    action();
    if (scope != null && source != null) scope.pulse(source, target);
  }

  @override
  State<MetalConnections> createState() => MetalConnectionsState();
}

class MetalConnectionsState extends State<MetalConnections>
    with SingleTickerProviderStateMixin {
  final targets = <String, List<GlobalKey>>{};
  final scrollTick = ValueNotifier<int>(0);
  final origin = GlobalKey();
  late final animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );
  Offset? from;
  String target = 'panel';
  void pulse(Offset source, String destination) {
    if (MediaQuery.disableAnimationsOf(context)) return;
    from = source;
    target = destination;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() {});
        animation.forward(from: 0);
      }
    });
  }

  Rect? rect(String name) {
    for (final key in (targets[name] ?? const <GlobalKey>[]).reversed) {
      final box = key.currentContext?.findRenderObject();
      if (box is RenderBox && box.attached && box.hasSize && !box.size.isEmpty)
        return box.localToGlobal(Offset.zero) & box.size;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => _ConnectionScope(
    state: this,
    child: Stack(
      key: origin,
      fit: StackFit.expand,
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: (_) {
            scrollTick.value++;
            return false;
          },
          child: widget.child,
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _InteractionPainter(
                animation,
                () => from,
                () => rect(target) ?? rect('content'),
                () => origin.currentContext?.findRenderObject(),
              ),
            ),
          ),
        ),
      ],
    ),
  );
  @override
  void dispose() {
    animation.dispose();
    scrollTick.dispose();
    super.dispose();
  }
}

class _ConnectionScope extends InheritedWidget {
  const _ConnectionScope({required this.state, required super.child});
  final MetalConnectionsState state;
  @override
  bool updateShouldNotify(_ConnectionScope old) => false;
}

class MetalLinkTarget extends StatefulWidget {
  const MetalLinkTarget({super.key, required this.name, required this.child});
  final String name;
  final Widget child;
  @override
  State<MetalLinkTarget> createState() => _MetalLinkTargetState();
}

class _MetalLinkTargetState extends State<MetalLinkTarget> {
  final anchor = GlobalKey();
  MetalConnectionsState? scope;
  void unregister(String name) {
    scope?.targets[name]?.remove(anchor);
    if (scope?.targets[name]?.isEmpty ?? false) scope?.targets.remove(name);
  }

  void register() {
    scope = MetalConnections.of(context);
    final list = scope?.targets.putIfAbsent(widget.name, () => []);
    if (list != null && !list.contains(anchor)) list.add(anchor);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    register();
  }

  @override
  void didUpdateWidget(MetalLinkTarget old) {
    super.didUpdateWidget(old);
    if (old.name != widget.name) {
      unregister(old.name);
      register();
    }
  }

  @override
  void deactivate() {
    unregister(widget.name);
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    register();
  }

  @override
  void dispose() {
    unregister(widget.name);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SizedBox(key: anchor, child: widget.child);
}

class _InteractionPainter extends CustomPainter {
  _InteractionPainter(
    this.animation,
    this.source,
    this.destination,
    this.origin,
  ) : super(repaint: animation);
  final Animation<double> animation;
  final Offset? Function() source;
  final Rect? Function() destination;
  final RenderObject? Function() origin;
  @override
  void paint(Canvas canvas, Size size) {
    if (animation.value <= 0 || animation.value >= 1) return;
    final start = source(), rect = destination(), box = origin();
    if (start == null || rect == null || box is! RenderBox) return;
    final a = box.globalToLocal(start),
        r = Rect.fromPoints(
          box.globalToLocal(rect.topLeft),
          box.globalToLocal(rect.bottomRight),
        );
    final b = Offset(a.dx.clamp(r.left, r.right), r.top);
    final middle = Offset(a.dx, b.dy);
    final path = Path()
      ..moveTo(a.dx, a.dy)
      ..lineTo(middle.dx, middle.dy)
      ..lineTo(b.dx, b.dy);
    final t = Curves.easeOutCubic.transform(animation.value);
    canvas.drawPath(
      path,
      Paint()
        ..color = alignGold.withValues(alpha: .4 * (1 - animation.value))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    for (final metric in path.computeMetrics()) {
      for (var i = 0; i < 6; i++) {
        final tangent = metric.getTangentForOffset(
          (metric.length * t - i * 3).clamp(0.0, metric.length),
        );
        if (tangent != null)
          canvas.drawCircle(
            tangent.position,
            1.6 - i * .18,
            Paint()
              ..color = (i == 0 ? const Color(0xffffedc0) : alignGold)
                  .withValues(alpha: (1 - animation.value) * (1 - i / 7)),
          );
      }
    }
  }

  @override
  bool shouldRepaint(_InteractionPainter old) => true;
}
