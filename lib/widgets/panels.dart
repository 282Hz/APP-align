import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/theme.dart';
import 'metal.dart';
import '../services/workspace_controller.dart';

Future<T?> panel<T>(
  BuildContext context,
  String title,
  Widget Function(BuildContext) builder, {
  Color? barrierColor,
  double maxWidth = 680,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  barrierColor: barrierColor ?? const Color(0x38000000),
  constraints: BoxConstraints(maxWidth: maxWidth),
  builder: (context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .88,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 18, right: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '닫기',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
              child: MetalLinkTarget(name: 'panel', child: builder(context)),
            ),
          ),
        ],
      ),
    ),
  ),
);

ButtonStyle tonalActionStyle(BuildContext context) {
  final colors = Theme.of(context).colorScheme;
  return FilledButton.styleFrom(
    backgroundColor: colors.secondaryContainer,
    foregroundColor: colors.onSecondaryContainer,
  );
}

Future<String?> askText(
  BuildContext context,
  String title, {
  String value = '',
  String label = '이름',
  bool multiline = false,
}) async {
  final input = TextEditingController(text: value);
  final result = await panel<String>(
    context,
    title,
    (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: input,
          autofocus: true,
          minLines: multiline ? 4 : 1,
          maxLines: multiline ? 8 : 1,
          decoration: InputDecoration(labelText: label),
          onSubmitted: multiline
              ? null
              : (s) {
                  if (s.trim().isNotEmpty) Navigator.pop(ctx, s.trim());
                },
        ),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            onPressed: () {
              if (input.text.trim().isNotEmpty)
                Navigator.pop(ctx, input.text.trim());
            },
            child: const Text('저장'),
          ),
        ),
      ],
    ),
  );
  // A closing sheet still owns its TextField during the reverse transition.
  Future<void>.delayed(const Duration(milliseconds: 400), input.dispose);
  return result;
}

Future<bool> confirmDelete(
  BuildContext context,
  String message, {
  String title = '삭제',
  String action = '삭제',
}) async =>
    await panel<bool>(
      context,
      title,
      (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(message),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('취소'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(action),
              ),
            ],
          ),
        ],
      ),
      barrierColor: const Color(0x66000000),
    ) ??
    false;

class ToolButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap, onLongPress;
  final double size;
  const ToolButton({
    super.key,
    required this.label,
    required this.icon,
    this.selected = false,
    this.onTap,
    this.onLongPress,
    this.size = 0,
  });
  @override
  Widget build(BuildContext context) => SizedBox(
    width: size > 0 ? size : 36,
    height: size > 0 ? size : 36,
    child: Tooltip(
      message: label,
      child: MetalButton(
        label: label,
        selected: selected,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Icon(icon, size: 20),
      ),
    ),
  );
}

class OptionRow<T> extends StatelessWidget {
  const OptionRow({
    super.key,
    required this.label,
    required this.choices,
    required this.isSelected,
    required this.onChanged,
  });

  final String label;
  final List<(T, String)> choices;
  final bool Function(T) isSelected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 60,
            child: Text(label, style: const TextStyle(fontSize: 12)),
          ),
          Expanded(
            child: Row(
              children: [
                for (final (value, title) in choices)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 3),
                      child: SizedBox(
                        height: 32,
                        child: MetalButton(
                          label: title,
                          selected: isSelected(value),
                          onTap: () => onChanged(value),
                          child: Center(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class SwatchRow extends StatelessWidget {
  const SwatchRow({
    super.key,
    required this.colors,
    required this.selected,
    required this.onChanged,
    required this.onCustom,
  });

  final List<int> colors;
  final int selected;
  final ValueChanged<int> onChanged;
  final VoidCallback onCustom;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (final color in colors)
        Expanded(
          child: IconButton(
            tooltip: '색상 #${color.toRadixString(16).substring(2)}',
            onPressed: () => onChanged(color),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minHeight: 38),
            icon: Container(
              width: 27,
              height: 27,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Color(color),
                border: Border.all(
                  color: selected == color
                      ? alignGold
                      : Theme.of(context).colorScheme.outlineVariant,
                  width: selected == color ? 2 : 1,
                ),
              ),
            ),
          ),
        ),
      Expanded(
        child: IconButton(
          tooltip: '사용자 지정 색상',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minHeight: 38),
          onPressed: onCustom,
          icon: const Icon(Icons.palette_outlined, size: 19),
        ),
      ),
    ],
  );
}

Future<int?> colorPanel(
  BuildContext context,
  WorkspaceController c, {
  int? initial,
}) => panel<int>(
  context,
  '색상',
  (ctx) => ColorPalette(
    controller: c,
    initial: initial ?? c.color,
    onApply: (color) => Navigator.pop(ctx, color),
  ),
);

class ColorPalette extends StatefulWidget {
  const ColorPalette({
    super.key,
    required this.controller,
    required this.initial,
    required this.onApply,
  });
  final WorkspaceController controller;
  final int initial;
  final ValueChanged<int> onApply;

  @override
  State<ColorPalette> createState() => _ColorPaletteState();
}

class _ColorPaletteState extends State<ColorPalette> {
  late int selected;
  late List<int> custom;
  late double hue, saturation, value;
  int? editingColor, replacingColor;
  final hex = TextEditingController();

  @override
  void initState() {
    super.initState();
    custom = List<int>.from(widget.controller.settings['customColors'] ?? []);
    _syncColor(widget.initial);
  }

  @override
  void dispose() {
    hex.dispose();
    super.dispose();
  }

  void _syncColor(int color, {bool updateHex = true}) {
    selected = color;
    final hsv = HSVColor.fromColor(Color(color));
    hue = hsv.hue;
    saturation = hsv.saturation;
    value = hsv.value;
    if (updateHex)
      hex.text = (color & 0xffffff)
          .toRadixString(16)
          .padLeft(6, '0')
          .toUpperCase();
  }

  void _saveCustomColor(int color) {
    final index = custom.indexOf(replacingColor ?? color);
    if (replacingColor != null) custom.remove(replacingColor);
    if (!baseColors.contains(color) && !custom.contains(color)) {
      custom.insert(index < 0 ? custom.length : index, color);
    }
    replacingColor = null;
    widget.controller.setting('customColors', List.of(custom));
  }

  void _apply(int color) {
    if (replacingColor != null) _saveCustomColor(color);
    final recent = List<int>.from(
      widget.controller.settings['recentColors'] ?? [],
    )..remove(color);
    recent.insert(0, color);
    widget.controller.setting('recentColors', recent.take(8).toList());
    widget.onApply(color);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final spectrumWidth = math.min(300.0, constraints.maxWidth);
      return Column(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).scaffoldBackgroundColor,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final color in {
                  ...baseColors,
                  ...custom,
                  ...List<int>.from(
                    widget.controller.settings['recentColors'] ?? [],
                  ),
                })
                  GestureDetector(
                    onTap: () => _apply(color),
                    onLongPress: custom.contains(color)
                        ? () => setState(() => editingColor = color)
                        : null,
                    child: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: Color(color),
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: color == selected ? graphite : Colors.black12,
                          width: color == selected ? 2 : 1,
                        ),
                      ),
                    ),
                  ),
                ToolButton(
                  label: replacingColor == null ? '색상 추가' : '색상 수정 저장',
                  icon: replacingColor == null ? Icons.add : Icons.check,
                  onTap: () => setState(() => _saveCustomColor(selected)),
                ),
              ],
            ),
          ),
          if (editingColor case final color?)
            Wrap(
              children: [
                TextButton(
                  onPressed: () => setState(() {
                    _syncColor(color);
                    replacingColor = color;
                    editingColor = null;
                  }),
                  child: const Text('수정'),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    custom.remove(color);
                    widget.controller.setting('customColors', List.of(custom));
                    editingColor = null;
                  }),
                  child: const Text('삭제'),
                ),
              ],
            ),
          const SizedBox(height: 14),
          GestureDetector(
            onPanDown: (d) {
              setState(() {
                saturation = (d.localPosition.dx / spectrumWidth).clamp(0, 1);
                value = 1 - (d.localPosition.dy / 120).clamp(0, 1);
                selected = HSVColor.fromAHSV(
                  1,
                  hue,
                  saturation,
                  value,
                ).toColor().toARGB32();
                hex.text = selected
                    .toRadixString(16)
                    .substring(2)
                    .toUpperCase();
              });
            },
            onPanUpdate: (d) {
              setState(() {
                saturation = (d.localPosition.dx / spectrumWidth).clamp(0, 1);
                value = 1 - (d.localPosition.dy / 120).clamp(0, 1);
                selected = HSVColor.fromAHSV(
                  1,
                  hue,
                  saturation,
                  value,
                ).toColor().toARGB32();
                hex.text = selected
                    .toRadixString(16)
                    .substring(2)
                    .toUpperCase();
              });
            },
            child: Container(
              width: spectrumWidth,
              height: 120,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Colors.white,
                    HSVColor.fromAHSV(1, hue, 1, 1).toColor(),
                  ],
                ),
              ),
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black],
                  ),
                ),
              ),
            ),
          ),
          Slider(
            value: hue,
            max: 360,
            onChanged: (v) => setState(() {
              hue = v;
              selected = HSVColor.fromAHSV(
                1,
                hue,
                saturation,
                value,
              ).toColor().toARGB32();
              hex.text = selected.toRadixString(16).substring(2).toUpperCase();
            }),
          ),
          Row(
            children: [
              Container(width: 40, height: 40, color: Color(selected)),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: hex,
                  decoration: const InputDecoration(
                    prefixText: '#',
                    labelText: 'HEX',
                  ),
                  maxLength: 6,
                  onChanged: (v) {
                    final n = int.tryParse(v, radix: 16);
                    if (n != null && v.length == 6)
                      setState(
                        () => _syncColor(0xff000000 | n, updateHex: false),
                      );
                  },
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(
                onPressed: () => _apply(selected),
                child: const Text('적용'),
              ),
            ],
          ),
        ],
      );
    },
  );
}

class ToolSizing extends InheritedWidget {
  final double size;
  const ToolSizing({super.key, required this.size, required super.child});
  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ToolSizing>()?.size ?? 48;
  @override
  bool updateShouldNotify(covariant ToolSizing oldWidget) =>
      oldWidget.size != size;
}

/// Keeps the document and its toolbar laid out while intercepting interaction.
class BigBOverlay extends StatelessWidget {
  const BigBOverlay({
    super.key,
    required this.side,
    required this.left,
    required this.onClose,
    required this.minHeight,
    required this.child,
    required this.width,
    this.expanded = false,
    this.onExpand,
    this.autofocus = true,
  });

  final bool side, left, expanded, autofocus;
  final double minHeight, width;
  final VoidCallback? onExpand;
  final VoidCallback onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final theme = Theme.of(context);
      return Stack(
        children: [
          Positioned.fill(
            child: ModalBarrier(
              color: Colors.black.withValues(alpha: .06),
              dismissible: true,
              onDismiss: onClose,
              semanticsLabel: '설정 닫기',
            ),
          ),
          Align(
            alignment: side && !expanded
                ? (left ? Alignment.centerLeft : Alignment.centerRight)
                : Alignment.bottomCenter,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 1, end: 0),
              duration: motion,
              curve: Curves.easeOutCubic,
              builder: (_, position, content) => FractionalTranslation(
                translation: side && !expanded
                    ? Offset(left ? -position : position, 0)
                    : Offset(0, position),
                child: content,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: minHeight.clamp(0.0, box.maxHeight),
                  maxHeight: expanded || minHeight > 0
                      ? box.maxHeight
                      : box.maxHeight * .85,
                  minWidth: width,
                  maxWidth: width,
                ),
                child: Material(
                  key: const ValueKey('big-b'),
                  color: theme.colorScheme.surface,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    side: BorderSide(color: theme.colorScheme.outlineVariant),
                    borderRadius: side
                        ? BorderRadius.horizontal(
                            left: left
                                ? Radius.zero
                                : const Radius.circular(16),
                            right: left
                                ? const Radius.circular(16)
                                : Radius.zero,
                          )
                        : const BorderRadius.vertical(top: Radius.circular(20)),
                  ),
                  child: FocusScope(
                    autofocus: autofocus,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onVerticalDragEnd: (event) {
                            final velocity = event.primaryVelocity ?? 0;
                            if (velocity > 140) onClose();
                            if (velocity < -140 && !expanded) onExpand?.call();
                          },
                          onHorizontalDragEnd: !side
                              ? null
                              : (event) {
                                  if ((event.primaryVelocity ?? 0) *
                                          (left ? -1 : 1) >
                                      140)
                                    onClose();
                                },
                          child: SizedBox(
                            height: side ? 7 : 16,
                            width: 88,
                            child: Center(
                              child: Container(
                                height: 3,
                                width: side ? 0 : 28,
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.outlineVariant,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Flexible(child: child),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

Future<T?> leftPanel<T>(
  BuildContext context,
  String title,
  Widget Function(BuildContext) builder, {
  bool settingsPage = false,
  Widget? footer,
}) => Navigator.of(context).push<T>(
  PageRouteBuilder<T>(
    opaque: false,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black26,
    transitionDuration: motion,
    reverseTransitionDuration: motion,
    pageBuilder: (context, _, _) => Align(
      alignment: Alignment.centerLeft,
      child: SizedBox(
        width:
            settingsPage &&
                MediaQuery.orientationOf(context) == Orientation.portrait
            ? MediaQuery.sizeOf(context).width
            : math.min(360, MediaQuery.sizeOf(context).width * .75),
        child: Material(
          color: Theme.of(context).colorScheme.surface,
          child: SafeArea(
            child: Column(
              children: [
                ListTile(
                  title: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  trailing: IconButton(
                    tooltip: '닫기',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.zero,
                    children: [builder(context)],
                  ),
                ),
                ?footer,
              ],
            ),
          ),
        ),
      ),
    ),
    transitionsBuilder: (_, animation, _, child) => SlideTransition(
      position: Tween(
        begin: const Offset(-1, 0),
        end: Offset.zero,
      ).chain(CurveTween(curve: Curves.easeOutCubic)).animate(animation),
      child: child,
    ),
  ),
);

Future<T?> contextMenu<T>(
  BuildContext context,
  Offset anchor,
  List<PopupMenuEntry<T>> entries,
) {
  final overlay =
      Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
  final local = overlay.globalToLocal(anchor);
  return showMenu<T>(
    context: context,
    position: RelativeRect.fromSize(
      Rect.fromLTWH(local.dx, local.dy, 0, 0),
      overlay.size,
    ),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    elevation: 3,
    menuPadding: const EdgeInsets.symmetric(vertical: 3),
    items: entries,
  );
}
