import 'package:flutter/material.dart';

import '../models/workspace.dart';

TextAlign documentTextAlign(String value) => switch (value) {
  'center' => TextAlign.center,
  'right' => TextAlign.right,
  _ => TextAlign.left,
};

TextStyle documentTextStyle(
  PageObject object, {
  double scale = 1,
  String? fallbackFont,
}) => TextStyle(
  fontSize: object.fontSize * scale,
  color: Color(object.color),
  backgroundColor: object.textBackground == null
      ? null
      : Color(object.textBackground!),
  height: object.lineHeight,
  fontFamily: object.fontFamily ?? fallbackFont ?? 'sans-serif',
  fontFamilyFallback: const ['Malgun Gothic', 'Noto Sans CJK KR'],
  fontWeight: object.bold ? FontWeight.bold : FontWeight.normal,
  fontStyle: object.italic ? FontStyle.italic : FontStyle.normal,
  decoration: TextDecoration.combine([
    if (object.underline) TextDecoration.underline,
    if (object.strike) TextDecoration.lineThrough,
  ]),
);

void applyObjectTextDefaults(PageObject object, Map<String, Object?> values) {
  if (values.containsKey('textSize'))
    object.fontSize = (values['textSize'] as num?)?.toDouble() ?? 18;
  if (values.containsKey('fontFamily'))
    object.fontFamily = values['fontFamily'] as String?;
  if (values.containsKey('textColor'))
    object.color = values['textColor'] as int? ?? 0xff29333d;
  if (values.containsKey('textBackground'))
    object.textBackground = values['textBackground'] as int?;
  if (values.containsKey('textAlign'))
    object.align = values['textAlign'] as String? ?? 'left';
  if (values.containsKey('textLineHeight'))
    object.lineHeight = (values['textLineHeight'] as num?)?.toDouble() ?? 1.35;
  if (values.containsKey('textBold')) object.bold = values['textBold'] == true;
  if (values.containsKey('textItalic'))
    object.italic = values['textItalic'] == true;
  if (values.containsKey('textUnderline'))
    object.underline = values['textUnderline'] == true;
  if (values.containsKey('textStrike'))
    object.strike = values['textStrike'] == true;
}

TextSpan documentTextSpan(
  String text,
  List<DocumentTextRun> runs,
  TextStyle base, {
  double scale = 1,
  TextRange composing = TextRange.empty,
}) {
  if (text.isEmpty || runs.isEmpty && !composing.isValid) {
    return TextSpan(text: text, style: base);
  }
  final boundaries = <int>{0, text.length};
  for (final run in runs) {
    boundaries
      ..add(run.start.clamp(0, text.length))
      ..add(run.end.clamp(0, text.length));
  }
  if (composing.isValid) {
    boundaries
      ..add(composing.start.clamp(0, text.length))
      ..add(composing.end.clamp(0, text.length));
  }
  final offsets = boundaries.toList()..sort();
  return TextSpan(
    style: base,
    children: [
      for (var i = 0; i < offsets.length - 1; i++)
        TextSpan(
          text: text.substring(offsets[i], offsets[i + 1]),
          style: _rangeStyle(runs, offsets[i], base, scale, composing),
        ),
    ],
  );
}

TextStyle? _rangeStyle(
  List<DocumentTextRun> runs,
  int offset,
  TextStyle base,
  double scale,
  TextRange composing,
) {
  final values = <String, Object>{};
  for (final run in runs) {
    if (run.start <= offset && offset < run.end) values.addAll(run.style);
  }
  final composingHere =
      composing.isValid && composing.start <= offset && offset < composing.end;
  if (values.isEmpty && !composingHere) return null;
  final underline =
      values['textUnderline'] as bool? ??
      (base.decoration?.contains(TextDecoration.underline) ?? false);
  final strike =
      values['textStrike'] as bool? ??
      (base.decoration?.contains(TextDecoration.lineThrough) ?? false);
  final weight = values['textBold'] as bool?;
  final italic = values['textItalic'] as bool?;
  final size = values['textSize'] as num?;
  return TextStyle(
    fontFamily: values['fontFamily'] as String?,
    fontSize: size == null ? null : size.toDouble() * scale,
    color: values['textColor'] is int
        ? Color(values['textColor'] as int)
        : null,
    backgroundColor: values['textBackground'] is int
        ? Color(values['textBackground'] as int)
        : null,
    fontWeight: weight == null
        ? null
        : weight
        ? FontWeight.bold
        : FontWeight.normal,
    fontStyle: italic == null
        ? null
        : italic
        ? FontStyle.italic
        : FontStyle.normal,
    decoration: TextDecoration.combine([
      if (underline || composingHere) TextDecoration.underline,
      if (strike) TextDecoration.lineThrough,
    ]),
  );
}

/// UTF-16 offsets use the same coordinate system as EditableText and the IME.
class DocumentTextController extends TextEditingController {
  List<DocumentTextRun> runs = [];
  final base = <String, Object?>{};
  double scale = 1;

  void load(PageObject object, {Map<String, Object?>? defaults}) {
    base
      ..clear()
      ..addAll({
        'fontFamily': object.fontFamily,
        'textColor': object.color,
        'textBackground': object.textBackground,
        'textSize': object.fontSize,
        'textAlign': object.align,
        'textLineHeight': object.lineHeight,
        'textBold': object.bold,
        'textItalic': object.italic,
        'textUnderline': object.underline,
        'textStrike': object.strike,
      });
    if (defaults != null) {
      for (final key in base.keys.toList()) {
        if (defaults.containsKey(key)) base[key] = defaults[key];
      }
    }
    value = TextEditingValue(
      text: object.text,
      selection: TextSelection.collapsed(offset: object.text.length),
    );
    runs = List.of(object.textRuns);
  }

  @override
  set value(TextEditingValue next) {
    final previous = value.text;
    if (next.text != previous && runs.isNotEmpty) {
      var start = 0;
      while (start < previous.length &&
          start < next.text.length &&
          previous.codeUnitAt(start) == next.text.codeUnitAt(start)) {
        start++;
      }
      var oldEnd = previous.length;
      var newEnd = next.text.length;
      while (oldEnd > start &&
          newEnd > start &&
          previous.codeUnitAt(oldEnd - 1) == next.text.codeUnitAt(newEnd - 1)) {
        oldEnd--;
        newEnd--;
      }
      final shift = newEnd - oldEnd;
      final inherited = <String, Object>{};
      if (start == oldEnd && newEnd > start) {
        for (final run in runs) {
          if (run.start < start && run.end >= start)
            inherited.addAll(run.style);
        }
      }
      runs = [
        for (final run in runs)
          if (run.end <= start)
            run
          else if (run.start >= oldEnd)
            DocumentTextRun(run.start + shift, run.end + shift, run.style)
          else if (run.start < start || run.end > oldEnd)
            DocumentTextRun(
              run.start < start ? run.start : start,
              run.end > oldEnd ? run.end + shift : newEnd,
              run.style,
            ),
      ];
      if (inherited.isNotEmpty)
        runs.add(DocumentTextRun(start, newEnd, inherited));
    }
    super.value = next;
  }

  bool apply(String key, Object value) {
    final range = selection;
    if (!range.isValid || range.isCollapsed || range.end > text.length)
      return false;
    final next = <DocumentTextRun>[];
    for (final run in runs) {
      if (!run.style.containsKey(key) ||
          run.end <= range.start ||
          run.start >= range.end) {
        next.add(run);
        continue;
      }
      final start = run.start.clamp(range.start, range.end);
      final end = run.end.clamp(range.start, range.end);
      if (run.start < start)
        next.add(DocumentTextRun(run.start, start, run.style));
      final rest = Map<String, Object>.of(run.style)..remove(key);
      if (rest.isNotEmpty) next.add(DocumentTextRun(start, end, rest));
      if (end < run.end) next.add(DocumentTextRun(end, run.end, run.style));
    }
    next.add(DocumentTextRun(range.start, range.end, {key: value}));
    runs = next;
    notifyListeners();
    return true;
  }

  void applyParagraphStyle(double size, bool bold) {
    final lines = _selectedLines();
    if (lines == null) return;
    final previous = selection;
    final end = lines.start + lines.lines.join('\n').length;
    if (end == lines.start) return;
    selection = TextSelection(baseOffset: lines.start, extentOffset: end);
    apply('textSize', size);
    apply('textBold', bold);
    selection = previous;
  }

  void replaceSelection(String replacement) {
    final range = selection.isValid
        ? selection
        : TextSelection.collapsed(offset: text.length);
    value = TextEditingValue(
      text: text.replaceRange(range.start, range.end, replacement),
      selection: TextSelection.collapsed(
        offset: range.start + replacement.length,
      ),
    );
  }

  void resetSelectedStyle() {
    final r = selection;
    if (!r.isValid || r.isCollapsed) return;
    runs = [
      for (final run in runs)
        if (run.end <= r.start || run.start >= r.end)
          run
        else ...[
          if (run.start < r.start)
            DocumentTextRun(run.start, r.start, run.style),
          if (run.end > r.end) DocumentTextRun(r.end, run.end, run.style),
        ],
    ];
    notifyListeners();
  }

  bool isMixed(String key) {
    final r = selection;
    if (!r.isValid || r.isCollapsed) return false;
    final values = <Object?>{};
    final boundaries = <int>{
      r.start,
      r.end,
      for (final run in runs) ...[
        run.start.clamp(r.start, r.end),
        run.end.clamp(r.start, r.end),
      ],
    }.toList()..sort();
    for (final start in boundaries.take(boundaries.length - 1)) {
      values.add(_styleAt(key, start));
    }
    return values.length > 1;
  }

  Object? _styleAt(String key, int offset) {
    for (final run in runs.reversed) {
      if (run.start <= offset && offset < run.end && run.style.containsKey(key))
        return run.style[key];
    }
    return base[key];
  }

  Object? styleValue(String key) => selection.isValid
      ? _styleAt(
          key,
          selection.start == text.length && text.isNotEmpty
              ? selection.start - 1
              : selection.start,
        )
      : base[key];
  Object? atSelection(String key) =>
      selection.isValid && !selection.isCollapsed && !isMixed(key)
      ? styleValue(key)
      : null;

  static final _indent = RegExp(r'^ {2}');
  static final _list = RegExp(r'^(?:[•☐☑] |\d+\. )');

  ({int start, List<String> lines})? _selectedLines() {
    final range = selection;
    if (!range.isValid || range.end > text.length) return null;
    final start = range.start == 0
        ? 0
        : text.lastIndexOf('\n', range.start - 1) + 1;
    final last = !range.isCollapsed && text[range.end - 1] == '\n'
        ? range.end - 1
        : range.end;
    final nextLine = text.indexOf('\n', last);
    final end = nextLine < 0 ? text.length : nextLine;
    return (start: start, lines: text.substring(start, end).split('\n'));
  }

  bool hasLinePrefix(String mode) =>
      _selectedLines()?.lines.every((line) {
        if (mode == 'indent') return _indent.hasMatch(line);
        final content = line.replaceFirst(_indent, '');
        return switch (mode) {
          'bullet' => content.startsWith('• '),
          'number' => RegExp(r'^\d+\. ').hasMatch(content),
          'check' => content.startsWith('☐ ') || content.startsWith('☑ '),
          _ => false,
        };
      }) ??
      false;

  void toggleLinePrefix(String mode) {
    final target = _selectedLines();
    if (target == null) return;
    final remove = mode == 'outdent' || mode != 'indent' && hasLinePrefix(mode);
    var base = selection.baseOffset, extent = selection.extentOffset;
    var position = target.start + target.lines.join('\n').length;
    for (var index = target.lines.length - 1; index >= 0; index--) {
      final line = target.lines[index];
      position -= line.length;
      final indentation = _indent.firstMatch(line)?.end ?? 0;
      final indentationCommand = mode == 'indent' || mode == 'outdent';
      final insertion = indentationCommand ? position : position + indentation;
      final length = indentationCommand
          ? (remove ? indentation : 0)
          : (_list.firstMatch(line.substring(indentation))?.end ?? 0);
      final prefix = remove
          ? ''
          : switch (mode) {
              'indent' => '  ',
              'bullet' => '• ',
              'number' => '${index + 1}. ',
              'check' => '☐ ',
              _ => '',
            };
      int shift(int offset) => offset < insertion
          ? offset
          : offset < insertion + length
          ? insertion + prefix.length
          : offset + prefix.length - length;
      base = shift(base);
      extent = shift(extent);
      final updated = text.replaceRange(insertion, insertion + length, prefix);
      value = TextEditingValue(text: updated);
      position--;
    }
    selection = TextSelection(baseOffset: base, extentOffset: extent);
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) => documentTextSpan(
    text,
    runs,
    style ?? const TextStyle(),
    scale: scale,
    composing: withComposing && value.isComposingRangeValid
        ? value.composing
        : TextRange.empty,
  );
}
