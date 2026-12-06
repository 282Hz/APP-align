import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';

import '../../core/equation_input.dart';
import '../../widgets/document_tools.dart';

const equationFontSize = 24.0;

typedef EquationResult = ({String source, Uint8List png, Size size});

Future<EquationResult?> editEquation(
  BuildContext context, {
  required Color paper,
  required Color ink,
  String source = '',
  bool leftHand = false,
}) => showGeneralDialog<EquationResult>(
  context: context,
  barrierColor: Colors.transparent,
  transitionDuration: Duration.zero,
  pageBuilder: (routeContext, _, _) => SafeArea(
    child: AnimatedPadding(
      duration: const Duration(milliseconds: 150),
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(routeContext).bottom,
      ),
      child: _EquationSheet(
        source: source,
        paper: paper,
        ink: ink,
        leftHand: leftHand,
      ),
    ),
  ),
);

class _EquationSheet extends StatefulWidget {
  const _EquationSheet({
    required this.source,
    required this.paper,
    required this.ink,
    required this.leftHand,
  });
  final bool leftHand;
  final String source;
  final Color paper, ink;

  @override
  State<_EquationSheet> createState() => _EquationSheetState();
}

class _EquationSheetState extends State<_EquationSheet> {
  final _scroll = ScrollController();
  bool _expanded = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    void close() => Navigator.pop(context);
    return DocumentToolPanel(
      side: media.width >= 560 && media.width > media.height,
      left: widget.leftHand,
      expanded: _expanded,
      onResize: (value) => setState(() => _expanded = value),
      onClose: close,
      scroll: _scroll,
      child: Column(
        children: [
          Row(
            children: [
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  widget.source.isEmpty ? '수식 삽입' : '수식 편집',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: '닫기',
                icon: const Icon(Icons.close, size: 19),
                onPressed: close,
              ),
            ],
          ),
          Expanded(
            child: SingleChildScrollView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: _EquationEditor(
                source: widget.source,
                paper: widget.paper,
                ink: widget.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EquationEditor extends StatefulWidget {
  const _EquationEditor({
    required this.source,
    required this.paper,
    required this.ink,
  });

  final String source;
  final Color paper, ink;

  @override
  State<_EquationEditor> createState() => _EquationEditorState();
}

class _EquationEditorState extends State<_EquationEditor> {
  static const _templates = [
    ('분수', r'\frac{\square}{\square}', r'\frac{□}{□}'),
    ('제곱근', r'\sqrt{\square}', r'\sqrt{□}'),
    ('위 첨자', r'x^n', r'^{□}'),
    ('아래 첨자', r'x_n', r'_{□}'),
    ('합', r'\sum', r'\sum_{□}^{□} '),
    ('적분', r'\int', r'\int_{□}^{□} '),
    ('극한', r'\lim', r'\lim_{□\to□} '),
    (
      '행렬',
      r'\left(\begin{smallmatrix}a&b\\c&d\end{smallmatrix}\right)',
      r'\begin{pmatrix}□ & □ \\ □ & □\end{pmatrix}',
    ),
  ];

  late final _templateIcons = [
    for (final (_, symbol, _) in _templates)
      Math.tex(
        symbol,
        textStyle: const TextStyle(fontSize: 18),
        onErrorFallback: (_) => const Text('행렬'),
      ),
  ];

  final _captureKey = GlobalKey();
  final _focus = FocusNode();
  late final _input = TextEditingController(text: widget.source)
    ..addListener(_inputChanged);
  late String _lastSource = widget.source;
  Math? _preview;
  String? _error;
  bool _saving = false;
  bool _showSymbols = false;
  bool _tooLong = false;

  @override
  void initState() {
    super.initState();
    _updatePreview(widget.source);
  }

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _inputChanged() {
    if (_lastSource == _input.text) return;
    setState(() {
      _lastSource = _input.text;
      _updatePreview(_lastSource);
    });
  }

  void _updatePreview(String source) {
    _preview = null;
    _error = null;
    _tooLong = false;
    if (source.trim().isEmpty) return;
    if (source.length > equationInputLimit) {
      _tooLong = true;
      _error = '수식은 $equationInputLimit자까지 입력할 수 있어요.';
      return;
    }
    try {
      final tex = equationTex(source);
      if (tex.trim().isEmpty) return;
      final preview = Math.tex(
        tex,
        textScaleFactor: 1,
        textStyle: TextStyle(color: widget.ink, fontSize: equationFontSize),
        onErrorFallback: (_) => const SizedBox.shrink(),
      );
      if (preview.parseError != null) {
        _error = '괄호, 첨자 또는 수식 명령을 확인해 주세요.';
      } else {
        _preview = preview;
      }
    } on FormatException catch (error) {
      _error = error.message;
    }
  }

  void _replaceSelection(
    String value, {
    bool selectPlaceholder = false,
    TextEditingValue? original,
  }) {
    final input = original ?? _input.value;
    final selection = input.selection.isValid
        ? input.selection
        : TextSelection.collapsed(offset: input.text.length);
    final start = selection.start;
    final updated = input.text.replaceRange(start, selection.end, value);
    final slot = selectPlaceholder ? value.indexOf(equationPlaceholder) : -1;
    _input.value = TextEditingValue(
      text: updated,
      selection: slot < 0
          ? TextSelection.collapsed(offset: start + value.length)
          : TextSelection(
              baseOffset: start + slot,
              extentOffset: start + slot + 1,
            ),
    );
    _focus.requestFocus();
  }

  void _insertTemplate(String template) {
    final selection = _input.selection;
    final content = selection.isValid ? selection.textInside(_input.text) : '';
    final fill = content == equationPlaceholder ? '' : content;
    _replaceSelection(
      fill.isEmpty
          ? template
          : template.replaceFirst(equationPlaceholder, fill),
      selectPlaceholder: true,
    );
  }

  void _nextPlaceholder() {
    final selection = _input.selection;
    final start = selection.isValid ? selection.end : 0;
    final next = _input.text.indexOf(equationPlaceholder, start);
    final slot = next >= 0 ? next : _input.text.indexOf(equationPlaceholder);
    if (slot < 0) return;
    _focus.requestFocus();
    _input.selection = TextSelection(baseOffset: slot, extentOffset: slot + 1);
  }

  Future<void> _paste() async {
    final original = _input.value;
    ClipboardData? data;
    try {
      data = await Clipboard.getData(Clipboard.kTextPlain);
    } on PlatformException {
      // Provide the same feedback when the platform has no readable text.
    }
    if (!mounted || _input.value != original || _saving) return;
    final text = data?.text;
    if (text == null || text.trim().isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('복사한 수식 텍스트가 없어요.')));
      return;
    }
    _replaceSelection(text, original: original);
  }

  Future<void> _save() async {
    if (_saving) return;
    final resultSource = _input.text.trim();
    setState(() => _saving = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final boundary = _captureKey.currentContext?.findRenderObject();
      if (boundary is! RenderRepaintBoundary ||
          boundary.size.width <= 4 ||
          boundary.size.height <= 4) {
        setState(() => _error = '미리 볼 수 있는 수식을 입력해 주세요.');
        return;
      }
      final size = boundary.size;
      final ratio = math.min(
        4.0,
        math.min(
          4096 / size.longestSide,
          math.sqrt(4000000 / (size.width * size.height)),
        ),
      );
      final image = await boundary.toImage(pixelRatio: ratio);
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
        if (bytes == null) throw StateError('Could not encode equation');
        Navigator.pop(context, (
          source: resultSource,
          png: bytes.buffer.asUint8List(
            bytes.offsetInBytes,
            bytes.lengthInBytes,
          ),
          size: size,
        ));
      } finally {
        image.dispose();
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = '수식을 저장하지 못했어요. 다시 시도해 주세요.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasSlots = _input.text.contains(equationPlaceholder);
    final theme = Theme.of(context);
    final preview = _preview;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 76,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: widget.paper,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          child: preview == null
              ? Center(
                  child: Text('수식 미리보기', style: TextStyle(color: widget.ink)),
                )
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  child: RepaintBoundary(
                    key: _captureKey,
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: preview,
                    ),
                  ),
                ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _input,
          focusNode: _focus,
          readOnly: _saving,
          autocorrect: false,
          enableSuggestions: false,
          minLines: 1,
          maxLines: 3,
          style: const TextStyle(
            fontFamily: 'KaTeX_Typewriter',
            package: 'flutter_math_fork',
            fontFamilyFallback: ['monospace'],
          ),
          decoration: InputDecoration(
            labelText: '수식 입력',
            hintText: '(a+b)/c',
            errorText: _error,
            errorMaxLines: 2,
            suffixIcon: IconButton(
              tooltip: '수식 붙여넣기',
              onPressed: _saving ? null : _paste,
              icon: const Icon(Icons.content_paste),
            ),
          ),
        ),
        const SizedBox(height: 4),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 48 * _templates.length
                ? _templates.length
                : 4;
            return Wrap(
              children: [
                for (final (index, (name, _, template)) in _templates.indexed)
                  SizedBox(
                    width: constraints.maxWidth / columns,
                    child: Tooltip(
                      message: name,
                      excludeFromSemantics: true,
                      child: TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 48),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 3,
                          ),
                        ),
                        onPressed: _saving
                            ? null
                            : () => _insertTemplate(template),
                        child: Semantics(
                          label: name,
                          child: ExcludeSemantics(child: _templateIcons[index]),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        if (_showSymbols)
          Wrap(
            children: [
              for (final symbol in [
                'α',
                'β',
                'γ',
                'δ',
                'ε',
                'θ',
                'λ',
                'μ',
                'π',
                'ρ',
                'σ',
                'φ',
                'ω',
                'Δ',
                'Ω',
                '×',
                '÷',
                '±',
                '≤',
                '≥',
                '≠',
                '≈',
                '∞',
                '∂',
                '∇',
                '→',
              ])
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: _saving ? null : () => _replaceSelection(symbol),
                  child: Text(symbol),
                ),
            ],
          ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton(
              onPressed: _saving
                  ? null
                  : () => setState(() => _showSymbols = !_showSymbols),
              child: Text(_showSymbols ? '기호 접기' : '기호 더보기'),
            ),
            if (hasSlots)
              TextButton(
                onPressed: _saving ? null : _nextPlaceholder,
                child: const Text('다음 칸'),
              ),
            FilledButton(
              onPressed: preview == null || hasSlots || _saving || _tooLong
                  ? null
                  : _save,
              child: Text(
                _saving
                    ? '처리 중'
                    : widget.source.isEmpty
                    ? '삽입'
                    : '적용',
              ),
            ),
          ],
        ),
      ],
    );
  }
}
