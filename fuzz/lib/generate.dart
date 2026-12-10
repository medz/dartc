import 'dart:math';

/// A Dart program that [seed] chooses. It prints integers and never throws:
/// divisors are odd and shift counts are below 64.
///
/// Programs are small, so that one unsupported function does not refuse a
/// whole program. Each statement and declaration has its own line, which the
/// reducer removes.
String generate(int seed) => _Generator(Random(seed)).program();

const _literals = [
  '0',
  '1',
  '-1',
  '2',
  '7',
  '255',
  '0x7fffffffffffffff',
  '(-0x7fffffffffffffff - 1)',
  '0x100000000',
  '-0x80000000',
];

final class _Generator(final Random _random) {
  final _lines = <String>[];
  final _functions = <String>[];
  var _classes = 0;

  String program() {
    for (var i = _random.nextInt(3); i >= 0; i--) {
      _function();
    }
    if (_random.nextBool()) _class();
    _lines.add('void main() {');
    for (var i = 1 + _random.nextInt(4); i > 0; i--) {
      _lines.add('  print(${_result([])});');
    }
    _lines.add('}');
    return '${_lines.join('\n')}\n';
  }

  void _function() {
    final name = 'f${_functions.length}';
    final scope = ['a', 'b'];
    _lines.add('int $name(int a, int b) {');
    for (var i = _random.nextInt(4); i > 0; i--) {
      final local = 'v${scope.length}';
      _lines.add('  final $local = ${_expression(scope, 3)};');
      scope.add(local);
    }
    if (_random.nextInt(3) == 0) {
      _lines.add('  final g = (int x) => ${_expression([...scope, 'x'], 2)};');
      scope.add('g(${_expression(scope, 1)})');
    }
    _lines.add('  return ${_expression(scope, 3)};');
    _lines.add('}');
    _functions.add(name);
  }

  void _class() {
    final name = 'C${_classes++}';
    _lines
      ..add('class $name {')
      ..add('  final int a, b;')
      ..add('  $name(this.a, this.b);')
      ..add('  int m(int x) => ${_expression(['a', 'b', 'x'], 3)};')
      ..add('}');
  }

  /// A value for `main` to print.
  String _result(List<String> scope) => switch (_random.nextInt(4)) {
    0 when _classes > 0 =>
      'C${_random.nextInt(_classes)}(${_leaf(scope)}, ${_leaf(scope)})'
          '.m(${_leaf(scope)})',
    1 => '(${_leaf(scope)}, ${_leaf(scope)}).\$${1 + _random.nextInt(2)}',
    _ => _expression(scope, 2),
  };

  String _expression(List<String> scope, int depth) {
    if (depth == 0 || _random.nextInt(4) == 0) return _leaf(scope);
    String next() => _expression(scope, depth - 1);
    return switch (_random.nextInt(10)) {
      0 || 1 || 2 => '(${next()} ${_pick(['+', '-', '*'])} ${next()})',
      3 => '(${next()} ${_pick(['&', '|', '^'])} ${next()})',
      4 => '(${next()} ${_pick(['~/', '%'])} (${next()} | 1))',
      5 => '(${next()} ${_pick(['<<', '>>', '>>>'])} (${next()} & 63))',
      6 => '${_pick(['-', '~'])}(${next()})',
      7 =>
        '(${next()} ${_pick(['<', '<=', '==', '!='])} ${next()} '
            '? ${next()} : ${next()})',
      8 when _functions.isNotEmpty =>
        '${_pick(_functions)}(${next()}, ${next()})',
      _ => _leaf(scope),
    };
  }

  String _leaf(List<String> scope) =>
      scope.isNotEmpty && _random.nextBool() ? _pick(scope) : _pick(_literals);

  T _pick<T>(List<T> choices) => choices[_random.nextInt(choices.length)];
}
