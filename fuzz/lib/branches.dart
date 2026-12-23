part of 'generate.dart';

/// Makes functions of branches alone. They set flags and optional numbers on
/// one way and ask them on another, among small numbers that often decide a
/// condition, so that what the optimizer knows about a way matters. Each
/// function runs with arguments that take different ways through it.
final class _Branches(super._random) extends _Generator {
  static const _types = <_Type>[.integer, .boolean, .boolean, .maybe];
  static const _arguments =
      '(0, 0), (1, 0), (0, 1), (5, 3), (-1, 2), (40, 40), (7, -9)';

  /// A callee with a branch and an effect, which becomes part of its callers.
  static const _step = '''
int step(int x) {
  note(x);
  return x & 1 == 0 ? x ^ 5 : x - 3;
}
''';

  @override
  String program() {
    for (var i = 0; i < 40; i++) {
      _function(const [.integer, .integer]);
    }
    _lines.add('void main() {');
    for (final (:name, parameters: _) in _functions) {
      _line('print([');
      _line('  for (final (a, b) in const [$_arguments]) $name(a, b),');
      _line('  state,');
      _line(']);');
    }
    _lines.add('}');
    return '$_prelude$_step${_lines.join('\n')}\n';
  }

  @override
  void _statement(int depth) {
    switch (_random.nextInt(depth > 0 ? 24 : 12)) {
      case 0 || 1 || 2 || 3 || 4 || 5:
        _declaration(_pick(_types), depth: 4);
      case 6 || 7 || 8:
        _assignment();
      case 9:
        _line('note(${_expression(.integer, 3)});');
      // Early ends keep most of a function from running.
      case 10 when _loops > 0:
        _jump();
      case 11 when _random.nextInt(3) == 0:
        _line(
          'if (${_expression(.boolean, 2)}) return ${_expression(.integer, 1)};',
        );
      case 12 || 13 || 14:
        _loop(depth);
      case _ when depth > 0:
        _choice(depth);
      case _:
        _assignment();
    }
  }

  @override
  String _integer(int depth) {
    String next(_Type type) => _expression(type, depth - 1);
    return switch (_random.nextInt(8)) {
      0 || 1 || 2 || 3 =>
        '(${next(.integer)} ${_pick(['+', '-', '^', '&', '|'])} '
            '${next(.integer)})',
      4 || 5 => '(${next(.maybe)} ?? ${next(.integer)})',
      _ => 'step(${next(.integer)})',
    };
  }

  @override
  String _boolean(int depth) {
    String next(_Type type) => _expression(type, depth - 1);
    return switch (_random.nextInt(8)) {
      0 || 1 || 2 =>
        '(${next(.integer)} ${_pick(['<', '<=', '>', '==', '!='])} '
            '${next(.integer)})',
      3 => '(${next(.maybe)} ${_pick(['==', '!='])} null)',
      4 ||
      5 ||
      6 => '(${next(.boolean)} ${_pick(['&&', '||'])} ${next(.boolean)})',
      _ => '!${next(.boolean)}',
    };
  }

  /// A constant condition would only cut away what follows it.
  @override
  String _leaf(_Type type) => switch (type) {
    .boolean => _variable(type) ?? '(${_leaf(.integer)} < ${_leaf(.integer)})',
    .maybe =>
      _variable(type) ?? '(${_leaf(.boolean)} ? ${_leaf(.integer)} : null)',
    _ => super._leaf(type),
  };

  @override
  List<String> _literals(_Type type) => const [
    '0',
    '1',
    '2',
    '3',
    '-1',
    '7',
    '31',
  ];
}
