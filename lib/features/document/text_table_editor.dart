import 'package:flutter/material.dart';

class TextTableEditor extends StatefulWidget {
  const TextTableEditor({
    super.key,
    required this.cells,
    required this.onApply,
  });

  final List<List<String>> cells;
  final ValueChanged<String> onApply;

  static (TextRange, List<List<String>>)? tableAt(String text, int offset) {
    for (final match in RegExp(
      r'^(?:\|[^\r\n]*\|(?:\r?\n|$)){3,}',
      multiLine: true,
    ).allMatches(text)) {
      if (offset < match.start || offset > match.end) continue;
      final rows = match.group(0)!.trimRight().split(RegExp(r'\r?\n'));
      final parts = [
        for (final row in rows)
          row
              .substring(1, row.length - 1)
              .split(RegExp(r'(?<!\\)\|'))
              .map((value) => value.trim().replaceAll(r'\|', '|'))
              .toList(),
      ];
      if (parts[1].any((cell) => !RegExp(r'^-+$').hasMatch(cell)) ||
          parts.first.length > 10 ||
          parts.length > 31 ||
          parts.any((row) => row.length != parts.first.length))
        continue;
      parts.removeAt(1);
      return (TextRange(start: match.start, end: match.end), parts);
    }
    return null;
  }

  @override
  State<TextTableEditor> createState() => _TextTableEditorState();
}

class _TextTableEditorState extends State<TextTableEditor> {
  late List<List<TextEditingController>> _cells;
  final _removed = <TextEditingController>[];
  int _row = 0, _column = 0;
  int get _columns => _cells.first.length;

  @override
  void initState() {
    super.initState();
    _cells = [
      for (final row in widget.cells)
        [for (final value in row) TextEditingController(text: value)],
    ];
  }

  @override
  void dispose() {
    for (final controller in _cells.expand((row) => row).followedBy(_removed)) {
      controller.dispose();
    }
    super.dispose();
  }

  void _apply() {
    String encode(Iterable<String> cells) =>
        '| ${cells.map((value) => value.replaceAll('|', r'\|')).join(' | ')} |';
    widget.onApply(
      [
        encode(_cells.first.map((cell) => cell.text)),
        encode(List.filled(_columns, '---')),
        for (final row in _cells.skip(1)) encode(row.map((cell) => cell.text)),
      ].join('\n'),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Wrap(
        children: [
          TextButton(
            onPressed: _cells.length >= 30
                ? null
                : () => setState(() {
                    _cells.insert(
                      ++_row,
                      List.generate(_columns, (_) => TextEditingController()),
                    );
                  }),
            child: const Text('행 추가'),
          ),
          TextButton(
            onPressed: _cells.length <= 2
                ? null
                : () => setState(() {
                    _removed.addAll(_cells.removeAt(_row));
                    _row = _row.clamp(0, _cells.length - 1);
                  }),
            child: const Text('행 삭제'),
          ),
          TextButton(
            onPressed: _columns >= 10
                ? null
                : () => setState(() {
                    _column++;
                    for (final row in _cells) {
                      row.insert(_column, TextEditingController());
                    }
                  }),
            child: const Text('열 추가'),
          ),
          TextButton(
            onPressed: _columns <= 1
                ? null
                : () => setState(() {
                    for (final row in _cells) {
                      _removed.add(row.removeAt(_column));
                    }
                    _column = _column.clamp(0, _columns - 1);
                  }),
            child: const Text('열 삭제'),
          ),
        ],
      ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Column(
          children: [
            for (final (row, cells) in _cells.indexed)
              Row(
                children: [
                  for (final (column, cell) in cells.indexed)
                    Padding(
                      key: ObjectKey(cell),
                      padding: const EdgeInsets.all(2),
                      child: SizedBox(
                        width: 91,
                        child: TextField(
                          controller: cell,
                          onTap: () => setState(() {
                            _row = row;
                            _column = column;
                          }),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: '${row + 1}행 ${column + 1}열',
                            filled: row == _row && column == _column,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
      TextButton(onPressed: _apply, child: const Text('표 적용')),
    ],
  );
}
