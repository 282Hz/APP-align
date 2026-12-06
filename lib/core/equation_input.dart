const equationPlaceholder = '□';
const equationInputLimit = 2048;

const _symbols = {
  'α': r'\alpha',
  'β': r'\beta',
  'γ': r'\gamma',
  'δ': r'\delta',
  'ε': r'\epsilon',
  'ζ': r'\zeta',
  'η': r'\eta',
  'θ': r'\theta',
  'ι': r'\iota',
  'κ': r'\kappa',
  'λ': r'\lambda',
  'μ': r'\mu',
  'ν': r'\nu',
  'ξ': r'\xi',
  'π': r'\pi',
  'ρ': r'\rho',
  'σ': r'\sigma',
  'τ': r'\tau',
  'υ': r'\upsilon',
  'φ': r'\phi',
  'χ': r'\chi',
  'ψ': r'\psi',
  'ω': r'\omega',
  'Γ': r'\Gamma',
  'Δ': r'\Delta',
  'Θ': r'\Theta',
  'Λ': r'\Lambda',
  'Ξ': r'\Xi',
  'Π': r'\Pi',
  'Σ': r'\Sigma',
  'Φ': r'\Phi',
  'Ψ': r'\Psi',
  'Ω': r'\Omega',
  'ϕ': r'\varphi',
  'ϵ': r'\varepsilon',
  '×': r'\times',
  '÷': r'\div',
  '⋅': r'\cdot',
  '·': r'\cdot',
  '±': r'\pm',
  '∓': r'\mp',
  '≤': r'\le',
  '≥': r'\ge',
  '≠': r'\ne',
  '≈': r'\approx',
  '∞': r'\infty',
  '∑': r'\sum',
  '∏': r'\prod',
  '∫': r'\int',
  '∂': r'\partial',
  '∇': r'\nabla',
  '→': r'\to',
  '∈': r'\in',
  '∉': r'\notin',
  '∝': r'\propto',
  'ℏ': r'\hbar',
  '°': r'^{\circ}',
  '−': '-',
  '⁄': '/',
  '∕': '/',
  '▒': ' ',
  equationPlaceholder: r'\square',
};

String equationTex(String input) {
  const fence = '\x60\x60\x60';
  var source = input.trim();
  var latex = source.startsWith(fence);
  source = source
      .replaceFirst(
        RegExp(
          '^$fence'
          r'(?:latex|tex|math)?[ \t]*\r?\n',
          caseSensitive: false,
        ),
        '',
      )
      .replaceFirst(
        RegExp(
          r'\r?\n'
          '$fence'
          r'$',
        ),
        '',
      )
      .trim();
  for (final (open, close) in const [
    (r'$$', r'$$'),
    (r'\[', r'\]'),
    (r'\(', r'\)'),
    (r'$', r'$'),
  ]) {
    if (source.length > open.length + close.length &&
        source.startsWith(open) &&
        source.endsWith(close)) {
      source = source
          .substring(open.length, source.length - close.length)
          .trim();
      latex = true;
      break;
    }
  }

  source = _scriptDigits(source, '⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ⁿⁱ', '0123456789+-=()ni', '^');
  source = _scriptDigits(source, '₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎', '0123456789+-=()', '_');
  source = source.replaceAllMapped(RegExp('[${_symbols.keys.join()}]'), (
    match,
  ) {
    final symbol = _symbols[match[0]]!;
    return symbol.startsWith(r'\') ? '$symbol ' : symbol;
  });
  if (latex ||
      RegExp(r'\\(?:begin|end|left|right)\b|\\[a-zA-Z]+\s*\{')
          .hasMatch(source)) {
    return source;
  }

  // Word's linear notation groups arguments in parentheses and uses / for
  // fractions. Leave TeX commands untouched unless they have Word arguments.
  final tokens = RegExp(
    r'\\[A-Za-z]+|\\.|[A-Za-z0-9.]+|\S',
    unicode: true,
  ).allMatches(source).map((match) => match[0]!).toList();
  return _LinearEquation(tokens).read().visible;
}

String _scriptDigits(
  String source,
  String symbols,
  String values,
  String script,
) => source.replaceAllMapped(RegExp('[$symbols]+'), (match) {
  final mapped = match[0]!
      .split('')
      .map((char) => values[symbols.indexOf(char)])
      .join();
  return '$script{$mapped}';
});

typedef _Term = ({String visible, String argument});

class _LinearEquation {
  _LinearEquation(this.tokens);
  final List<String> tokens;
  int position = 0;

  String? get next => position < tokens.length ? tokens[position] : null;
  String take() => tokens[position++];
  static const _operators = {
    '+',
    '-',
    '=',
    '<',
    '>',
    ',',
    ';',
    ':',
    '|',
    '&',
    '@',
    ')',
    ']',
    '}',
    r'\pm',
    r'\mp',
    r'\le',
    r'\ge',
    r'\ne',
    r'\approx',
    r'\to',
    r'\times',
    r'\cdot',
    r'\div',
    r'\in',
    r'\notin',
    r'\propto',
  };
  static const _groups = {'(': ')', '[': ']', '{': '}'};
  static const _accents = {
    '√': r'\sqrt',
    r'\sqrt': r'\sqrt',
    r'\hat': r'\hat',
    r'\bar': r'\bar',
    r'\vec': r'\vec',
    r'\dot': r'\dot',
    r'\overbar': r'\overline',
    r'\overline': r'\overline',
    r'\underline': r'\underline',
    r'\tilde': r'\tilde',
  };

  _Term read([String? end]) {
    final output = StringBuffer();
    while (next != null && next != end) {
      if (_operators.contains(next) || next == '/') {
        output.write('${take()} ');
        continue;
      }
      var term = _term();
      while (next == '/' &&
          position + 1 < tokens.length &&
          !_operators.contains(tokens[position + 1]) &&
          tokens[position + 1] != '/') {
        take();
        final denominator = _term();
        final fraction =
            r'\frac'
            '{${term.argument}}{${denominator.argument}}';
        term = (visible: fraction, argument: fraction);
      }
      output.write('${term.visible} ');
    }
    final value = output.toString().trimRight();
    return (visible: value, argument: value);
  }

  _Term _term() {
    final term = _atom();
    if (next != '^' && next != '_') return term;
    final suffix = StringBuffer();
    while (next == '^' || next == '_') {
      final script = take();
      if (next == null || _operators.contains(next) || next == '/') {
        throw const FormatException('위·아래 첨자에 값을 입력하세요.');
      }
      final token = next!;
      if (RegExp(r'^[a-zA-Z0-9]{2,}$').hasMatch(token) &&
          !RegExp(r'^\d+$').hasMatch(token)) {
        tokens[position] = token.substring(1);
        suffix.write('$script{${token[0]}}');
      } else {
        suffix.write('$script{${_atom().argument}}');
      }
    }
    final value = '${term.visible}$suffix';
    return (visible: value, argument: value);
  }

  _Term _atom() {
    final token = take();
    final end = _groups[token];
    if (end != null) {
      final group = read(end);
      if (next != end) throw const FormatException('괄호를 닫아 주세요.');
      take();
      return (visible: '$token${group.visible}$end', argument: group.argument);
    }
    if ((token == r'\matrix' || token == '■') && next == '(') {
      final matrix = _atom().argument.replaceAll('@', r'\\');
      final value =
          r'\begin{matrix}'
          '$matrix'
          r'\end{matrix}';
      return (visible: value, argument: value);
    }
    final accent = _accents[token];
    if (accent != null &&
        (next == '(' || next == '{' || token == '√' && next != null)) {
      final value = '$accent{${_atom().argument}}';
      return (visible: value, argument: value);
    }
    return (visible: token, argument: token);
  }
}
