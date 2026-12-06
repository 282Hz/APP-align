import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/workspace_controller.dart';

const alignEmojiFontFallback = [
  'Noto Color Emoji',
  'Segoe UI Emoji',
  'Apple Color Emoji',
];

const _categories = [
  ('🕘', '최근 사용'),
  ('😀', '표정·감정'),
  ('👋', '사람·신체'),
  ('🐻', '동물·자연'),
  ('🍎', '음식·음료'),
  ('🚗', '여행·장소'),
  ('⚽', '활동·스포츠'),
  ('💡', '사물'),
  ('❤️', '기호'),
  ('🏳️', '깃발'),
];

typedef _Emoji = ({
  String value,
  int category,
  String label,
  String keywords,
  List<String> tones,
});

Future<List<_Emoji>>? _catalog;
const _glyphs = MethodChannel('align_notes/emoji');

Future<List<_Emoji>> _loadCatalog() async {
  final bytes = await rootBundle.load('assets/emoji/catalog.json.gz');
  final payload = utf8.decode(
    gzip.decode(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    ),
  );
  final records = (jsonDecode(payload) as List).cast<List<Object?>>();
  final entries = [
    for (final row in records)
      (
        value: row[0] as String,
        category: row[1] as int,
        label: row[2] as String,
        keywords: row[3] as String,
        tones: (row[4] as List).cast<String>(),
      ),
  ];
  if (defaultTargetPlatform != TargetPlatform.android) return entries;
  try {
    final glyphs = await _glyphs.invokeListMethod<String>(
      'emojiGlyphs',
      [
        for (final emoji in entries) ...[emoji.value, ...emoji.tones],
      ],
    );
    if (glyphs == null) return entries;
    final supported = glyphs.toSet();
    return [
      for (final emoji in entries)
        if (supported.contains(emoji.value))
          (
            value: emoji.value,
            category: emoji.category,
            label: emoji.label,
            keywords: emoji.keywords,
            tones: emoji.tones.where(supported.contains).toList(),
          ),
    ];
  } on MissingPluginException {
    return entries;
  } on PlatformException {
    return entries;
  }
}

Future<String?> selectAlignEmoji(BuildContext context, WorkspaceController controller, {String? current}) async {
  FocusManager.instance.primaryFocus?.unfocus();
  final recent = (controller.settings['recentFolderEmojis'] as List? ?? const [])
      .whereType<String>().take(24).toList();
  final value = await showModalBottomSheet<String>(
    context: context, useSafeArea: true, isScrollControlled: true,
    barrierColor: Colors.transparent,
    constraints: const BoxConstraints(maxWidth: 500),
    builder: (context) {
      final view = MediaQuery.of(context);
      final keyboard = view.viewInsets.bottom;
      return Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: SizedBox(
          height: (view.size.height - keyboard - view.padding.top - 42).clamp(100.0, 420.0),
          child: _EmojiPicker(current: current, recent: recent),
        ),
      );
    },
  );
  if (value != null) {
    controller.setting('recentFolderEmojis', [value, ...recent.where((old) => old != value)].take(24).toList());
  }
  return value;
}

class _EmojiPicker extends StatefulWidget {
  final String? current;
  final List<String> recent;
  const _EmojiPicker({this.current, required this.recent});

  @override
  State<_EmojiPicker> createState() => _EmojiPickerState();
}

class _EmojiPickerState extends State<_EmojiPicker> {
  final _query = TextEditingController();
  final _grid = ScrollController();
  late final _loading = _initialize();
  late int _category = widget.recent.isEmpty ? 1 : 0;
  _Emoji? _showTones;

  Future<List<_Emoji>> _initialize() async {
    try {
      return await (_catalog ??= _loadCatalog());
    } catch (_) {
      _catalog = null;
      rethrow;
    }
  }

  void _refreshGrid(VoidCallback update) {
    if (_grid.hasClients) _grid.jumpTo(0);
    setState(update);
  }

  void _select(String value) {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.pop(context, value);
  }

  @override
  void dispose() {
    _query.dispose();
    _grid.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scheme = Theme.of(context).colorScheme;
      final accent = Theme.of(context).colorScheme.primary;
      final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final tight = box.maxHeight < 184 + (textScale - 1) * 68;
      final height = box.maxHeight.clamp(0.0, 420.0).toDouble();
      final terms = _query.text
          .trim()
          .toLowerCase()
          .split(RegExp(r'\s+'))
          .where((term) => term.isNotEmpty)
          .toList();
      return SizedBox(
        height: height,
        child: FutureBuilder<List<_Emoji>>(
          future: _loading,
          builder: (context, data) {
            final all = data.data ?? const <_Emoji>[];
            final results = terms.isEmpty
                ? const <_Emoji>[]
                : all
                      .where(
                        (emoji) => terms.every(
                          (term) =>
                              emoji.keywords.contains(term) ||
                              emoji.value == term,
                        ),
                      )
                      .toList();
            final tones = _showTones;
            final label = tones != null
                ? '피부색'
                : terms.isNotEmpty
                ? '검색 결과 ${results.length}개'
                : _categories[_category].$2;
            final entries = switch ((tones, terms.isNotEmpty, _category)) {
              (final base?, _, _) => [
                base,
                for (final tone in base.tones)
                  (
                    value: tone,
                    category: base.category,
                    label: '${base.label} 피부색',
                    keywords: '',
                    tones: <String>[],
                  ),
              ],
              (_, true, _) => results,
              (_, false, 0) => [
                for (final value in widget.recent)
                  for (final emoji in all)
                    if (emoji.value == value)
                      emoji
                    else if (emoji.tones.contains(value))
                      (
                        value: value,
                        category: emoji.category,
                        label: emoji.label,
                        keywords: emoji.keywords,
                        tones: <String>[],
                      ),
              ],
              _ => all.where((emoji) => emoji.category == _category).toList(),
            };
            final header = <Widget>[
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '이모지 선택',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 17,
                      ),
                    ),
                  ),
                  if (widget.current case final current?)
                    Text(
                      current,
                      semanticsLabel: '현재 이모지 $current',
                      style: const TextStyle(
                        fontSize: 23,
                        fontFamilyFallback: alignEmojiFontFallback,
                      ),
                    ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    tooltip: '닫기',
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              TextField(
                key: const Key('emoji-search'),
                controller: _query,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: '이모지 검색',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  contentPadding: const EdgeInsets.symmetric(
                    vertical: 10,
                    horizontal: 8,
                  ),
                  suffixIcon: IconButton(
                    onPressed: _query.text.isEmpty
                        ? null
                        : () => _refreshGrid(() {
                            _query.clear();
                            _showTones = null;
                          }),
                    tooltip: '검색어 지우기',
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ),
                onChanged: (_) => _refreshGrid(() => _showTones = null),
              ),
              const SizedBox(height: 4),
              LayoutBuilder(
                builder: (context, width) => SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var i = 0; i < _categories.length; i++)
                        _categoryTab(
                          i,
                          (width.maxWidth / _categories.length)
                              .clamp(29.0, 48.0)
                              .toDouble(),
                          accent,
                        ),
                    ],
                  ),
                ),
              ),
              SizedBox(
                height: 26,
                child: Row(
                  children: [
                    if (tones != null)
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(width: 30),
                        onPressed: () => _refreshGrid(() => _showTones = null),
                        tooltip: '이모지 목록으로 돌아가기',
                        icon: const Icon(Icons.arrow_back, size: 17),
                      ),
                    Text(
                      label,
                      style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ];
            final Widget grid;
            if (data.hasError) {
              grid = const Center(child: Text('이모지 목록을 불러오지 못했어요.'));
            } else if (!data.hasData) {
              grid = const Center(child: CircularProgressIndicator());
            } else if (entries.isEmpty) {
              grid = Center(
                child: Text(terms.isEmpty ? '최근 사용한 이모지가 없어요.' : '검색 결과가 없어요.'),
              );
            } else {
              grid = GridView.builder(
                key: const Key('emoji-grid'),
                controller: _grid,
                padding: const EdgeInsets.only(bottom: 6),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: box.maxWidth < 350 ? 7 : 8,
                  mainAxisExtent: 40,
                ),
                itemCount: entries.length,
                itemBuilder: (context, index) {
                  final emoji = entries[index];
                  final canShowTones = tones == null && emoji.tones.isNotEmpty;
                  return InkWell(
                    key: ValueKey('emoji-${emoji.value}'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => _select(emoji.value),
                    onLongPress: canShowTones
                        ? () => _refreshGrid(() => _showTones = emoji)
                        : null,
                    child: Semantics(
                      label: emoji.label,
                      selected: widget.current == emoji.value,
                      child: Ink(
                        decoration: BoxDecoration(
                          color: widget.current == emoji.value
                              ? accent.withValues(alpha: .20)
                              : null,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Center(
                          child: ExcludeSemantics(
                            child: Text(
                              emoji.value,
                              style: const TextStyle(
                                fontSize: 25,
                                fontFamilyFallback: alignEmojiFontFallback,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              );
            }
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: tight
                  ? SingleChildScrollView(
                      child: Column(
                        children: [
                          ...header,
                          SizedBox(height: 160, child: grid),
                        ],
                      ),
                    )
                  : Column(
                      children: [
                        ...header,
                        Expanded(child: grid),
                      ],
                    ),
            );
          },
        ),
      );
    },
  );

  Widget _categoryTab(int i, double width, Color color) {
    final selected = _category == i && _query.text.trim().isEmpty;
    final (icon, label) = _categories[i];
    return Semantics(
      label: label,
      button: true,
      selected: selected,
      child: InkWell(
        key: ValueKey('emoji-category-$i'),
        onTap: () => _refreshGrid(() {
          _category = i;
          _query.clear();
          _showTones = null;
          FocusManager.instance.primaryFocus?.unfocus();
        }),
        child: SizedBox(
          width: width,
          height: 36,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ExcludeSemantics(
                child: Text(
                  icon,
                  style: const TextStyle(
                    fontSize: 18,
                    fontFamilyFallback: alignEmojiFontFallback,
                  ),
                ),
              ),
              Container(
                height: 2,
                width: 20,
                color: selected ? color : Colors.transparent,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
