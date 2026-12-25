import 'dart:math';

part 'branches.dart';
part 'calls.dart';
part 'growth.dart';

/// A Dart program that [seed] chooses. It prints what it computes and always
/// ends: loops have small bounds, functions call only earlier ones, and
/// `main` catches what they throw. Divisors are odd or constant, shift
/// counts are below 64 and indices are within their list.
///
/// Each statement and declaration has its own line, which the reducer
/// removes.
String generate(int seed) => switch (seed % 5) {
  1 => _Branches(Random(seed)),
  3 => _Growth(Random(seed)),
  4 => _Calls(Random(seed)),
  _ => _Generator(Random(seed)),
}.program();

enum _Type(final String name, final List<String> literals) {
  integer('int', [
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
  ]),
  boolean('bool', ['true', 'false']),
  text('String', ["''", "'a'", "'xyz'", "'\\u0100b'", "'\\u{1D11E}'"]),
  maybe('int?', ['null', '3', '0x4000000000000000']),
  object('Object?', ['null', '5', "'o'", 'true', '-1', '(1, 2)']),
  op('Op', ['Add(3)', 'Scale(5)', 'Count(2)']),
  list('List<int>', ['<int>[1]', '<int>[4, 5, 6]']),
  texts('List<String>', ["<String>['p', 'qq']"]),
  ops('List<Op>', ['<Op>[Add(3)]', '<Op>[Scale(5), Count(2)]']),
}

/// Something that expressions can read, and statements can write if it is
/// mutable.
typedef _Variable = ({String name, _Type type, bool mutable});

const _note = '''
int state = 1;
int note(int x) => state = (state * 31 + x) & 0xffffffff;
''';

/// What every program declares: one call site reaches several classes, whose
/// methods read and write fields, and a value of each representation passes
/// through `Object?`.
const _prelude =
    '$_note'
    r'''
abstract class Op() {
  int apply(int x);
}
final class Add(final int k) implements Op {
  @override
  int apply(int x) => k + x;
}
final class Scale(final int k) implements Op {
  @override
  int apply(int x) {
    x++;
    return k * x;
  }
  @override
  bool operator ==(Object other) => other is Scale && other.k == k;
  @override
  int get hashCode => k;
}
final class Count(int n) implements Op {
  int n = n;
  @override
  int apply(int x) => n += x;
}
int at(int i, int length) {
  i &= 63;
  while (i >= length) i -= length;
  return i;
}
''';

/// Tells the representations behind `Object?` apart.
const _weigh = '''
int weigh(Object? x) {
  if (x == null) return 1;
  if (x is int) return x;
  if (x is String) return x.length + 10;
  if (x is bool) return x ? 2 : 3;
  return 4;
}
''';

/// What `pub/` may refuse. A program uses at most one of them, so that the
/// others still show what it builds.
enum _Rare() {
  none,
  bits,
  shift,
  unary,
  divisor,
  concatenation,
  switches,
  finallyBlock,
  typeTests,
  loopClosures,
}

base class _Generator(final Random _random) {
  final _lines = <String>[];
  final _functions = <({String name, List<_Type> parameters})>[];
  late final _rare = _random.nextBool() ? _Rare.none : _pick(_Rare.values);
  final _scope = <_Variable>[];
  var _names = 0, _indent = 1, _loops = 0;

  String program() {
    for (var i = 1 + _random.nextInt(4); i > 0; i--) {
      _function([
        for (var i = _random.nextInt(4); i >= 0; i--) _pick(_Type.values),
      ]);
    }
    _lines.add('void main() {');
    for (var i = 2 + _random.nextInt(4); i > 0; i--) {
      _line('try {');
      _nested(() => _line('print(${_call(1)});'));
      _line('} on int catch (e) {');
      _nested(() => _line("print('threw \$e');"));
      _line('}');
      _line('print(state);');
    }
    _lines.add('}');
    final tests = _rare == .typeTests ? _weigh : '';
    return '$_prelude$tests${_lines.join('\n')}\n';
  }

  void _function(List<_Type> parameters) {
    final name = 'f${_functions.length}';
    for (final type in parameters) {
      _declare(type, mutable: true);
    }
    final list = [for (final v in _scope) '${v.type.name} ${v.name}'];
    _lines.add('int $name(${list.join(', ')}) {');
    _statements(3 + _random.nextInt(5), 3);
    _line('return ${_expression(.integer, 2)};');
    _lines.add('}');
    _scope.clear();
    _functions.add((name: name, parameters: parameters));
  }

  void _line(String text) => _lines.add('${'  ' * _indent}$text');

  void _nested(void Function() body) {
    final outer = _scope.length;
    _indent++;
    body();
    _indent--;
    _scope.length = outer;
  }

  String _declare(_Type type, {required bool mutable}) {
    final name = 'v${_names++}';
    _scope.add((name: name, type: type, mutable: mutable));
    return name;
  }

  void _statements(int count, int depth) {
    for (var i = count; i > 0; i--) {
      _statement(depth);
    }
  }

  void _block(int depth) =>
      _nested(() => _statements(1 + _random.nextInt(3), depth - 1));

  void _statement(int depth) {
    switch (_random.nextInt(depth > 0 ? 16 : 8)) {
      case 0 || 1:
        _declaration(_pick(_Type.values));
      case 2 || 3:
        _assignment();
      case 4:
        _line('note(${_expression(.integer, 2)});');
      case 5:
        _change(_random.nextBool() ? (.list, .integer) : (.ops, .op));
      case 6:
        _line('if (${_expression(.boolean, 1)}) throw ${_leaf(.integer)};');
      case 7:
        _jump();
      case 8 || 9:
        _choice(depth);
      case 10 || 11 || 12:
        _loop(depth);
      case 13:
        _try(depth);
      case 15 when _rare == .switches:
        _switch(depth);
      case _ when _loops == 0 || _rare == .loopClosures:
        _closure();
      case _:
        _assignment();
    }
  }

  /// Writes or adds an element. Lists in loops stay small, and never lose
  /// their last element.
  void _change((_Type, _Type) types) {
    final (type, element) = types;
    final list = _variable(type);
    if (list == null) return _assignment();
    _line(switch (_random.nextInt(4)) {
      0 || 1 => '$list[${_index(list)}] = ${_expression(element, 2)};',
      // Only the list names what it holds while its storage grows.
      2 when type == .ops => _fill(list),
      _ => 'if ($list.length < 50) $list.add(${_expression(element, 1)});',
    });
    if (type == .ops && _random.nextBool()) _line(_visit(list));
  }

  String _fill(String list) =>
      'while ($list.length < ${_pick([9, 20, 50])}) '
      '$list.add(${_pick(['Add', 'Scale', 'Count'])}($list.length));';

  /// Asks every element, with an operand that cannot change the list.
  String _visit(String list) =>
      'for (final op in $list) note(op.apply(${_leaf(.integer)}));';

  void _declaration(_Type type, {int depth = 2}) {
    final value = _expression(type, depth);
    _line('${type.name} ${_declare(type, mutable: true)} = $value;');
  }

  void _jump() {
    final jump = _loops == 0 ? 'return 6' : _pick(['break', 'continue']);
    _line('if (${_expression(.boolean, 1)}) $jump;');
  }

  void _choice(int depth) {
    _line('if (${_expression(.boolean, 2)}) {');
    _block(depth);
    if (_random.nextBool()) {
      _line('} else {');
      _block(depth);
    }
    _line('}');
  }

  void _assignment() {
    final targets = [
      for (final v in _scope)
        if (v.mutable) v,
    ];
    final (:name, :type, mutable: _) = _pick(targets);
    _line(switch (type) {
      .integer when _random.nextInt(3) == 0 => '$name++;',
      .integer when _random.nextBool() =>
        '$name ${_pick(['+=', '-=', '*='])} ${_expression(type, 1)};',
      _ => '$name = ${_expression(type, 2)};',
    });
  }

  void _loop(int depth) {
    final bound = 1 + _random.nextInt(5);
    final counter = 'i${_names++}';
    final kind = _random.nextInt(3);
    _loops++;
    _line(switch (kind) {
      0 => 'for (var $counter = 0; $counter < $bound; $counter++) {',
      1 => 'for (var $counter = $bound; $counter > 0; $counter--) {',
      _ => 'for (var $counter = 0; $counter < $bound; $counter += 2) {',
    });
    _nested(() {
      _scope.add((name: counter, type: .integer, mutable: false));
      _statements(1 + _random.nextInt(4), depth - 1);
    });
    _line('}');
    _loops--;
  }

  void _try(int depth) {
    _line('try {');
    _block(depth);
    final finishes = _rare == .finallyBlock && _random.nextBool();
    final catches = !finishes || _random.nextBool();
    if (catches) {
      _line('} on int catch (e) {');
      _nested(() {
        _scope.add((name: 'e', type: .integer, mutable: false));
        _statements(1 + _random.nextInt(2), depth - 1);
      });
    }
    // A jump out of a finally block would discard the exception, which is
    // rare in programs, so it only notes that it ran.
    if (finishes) {
      _line('} finally {');
      _nested(() => _line('note(${_expression(.integer, 1)});'));
    }
    _line('}');
  }

  /// A function that reads and may write a variable outside it.
  void _closure() {
    final name = 'g${_names++}';
    final target = _variable(.integer, mutable: true);
    final body = _expression(.integer, 1);
    _line(
      target == null
          ? 'int $name(int x) => x + $body;'
          : 'int $name(int x) => $target += x + $body;',
    );
    _line('note($name(${_leaf(.integer)}));');
    _line('note($name(${_leaf(.integer)}));');
  }

  void _switch(int depth) {
    _line('switch (${_expression(.integer, 1)}) {');
    _indent++;
    for (final value in ['0', '1', '7']) {
      _line('case $value:');
      _block(depth);
    }
    _line('default:');
    _block(depth);
    _indent--;
    _line('}');
  }

  String _expression(_Type type, int depth) {
    if (depth == 0 || _random.nextInt(5) == 0) return _leaf(type);
    String next(_Type type) => _expression(type, depth - 1);
    if (_random.nextInt(8) == 0) {
      return '(${next(.boolean)} ? ${next(type)} : ${next(type)})';
    }
    return switch (type) {
      .integer => _integer(depth),
      .boolean => _boolean(depth),
      // One text in each keeps growth in a loop linear.
      .text => switch (_random.nextInt(4)) {
        0 => "'\${${next(.integer)}}'",
        1 => "'<\${${_leaf(.text)}}>'",
        2 when _rare == .concatenation => "(${_leaf(.text)} + 'z')",
        _ => _element(.texts) ?? _leaf(.text),
      },
      .maybe => next(.integer),
      .object => next(_pick([.integer, .boolean, .text, .maybe, .op])),
      .op => switch (_random.nextInt(4)) {
        0 => _element(.ops) ?? _leaf(.op),
        _ => '${_pick(['Add', 'Scale', 'Count'])}(${next(.integer)})',
      },
      .list => '<int>[${next(.integer)}, ${next(.integer)}]',
      .texts => '<String>[${next(.text)}, ${next(.text)}]',
      .ops => '<Op>[${next(.op)}, ${next(.op)}]',
    };
  }

  String _integer(int depth) {
    String next(_Type type) => _expression(type, depth - 1);
    switch (_random.nextInt(14)) {
      case 0 || 1 || 2:
        return '(${next(.integer)} ${_pick(['+', '-', '*', '&'])} '
            '${next(.integer)})';
      case 3:
        final divisor = _rare == .divisor
            ? '(${next(.integer)} * 2 + 1)'
            : _pick(['3', '10', '1000000007', '64']);
        return '(${next(.integer)} ${_pick(['~/', '%'])} $divisor)';
      case 4 when _rare == .shift:
        return '(${next(.integer)} ${_pick(['<<', '>>', '>>>'])} '
            '(${next(.integer)} & 63))';
      case 4 when _rare == .unary:
        return '${_pick(['-', '~'])}(${next(.integer)})';
      case 4 when _rare == .bits:
        return '(${next(.integer)} ${_pick(['|', '^'])} ${next(.integer)})';
      case 5 || 6 when _functions.isNotEmpty && _loops < 2:
        return _call(depth);
      case 7:
        return '${next(.op)}.apply(${next(.integer)})';
      case 8 when _rare == .typeTests:
        return 'weigh(${next(.object)})';
      case 9:
        return '(${next(.maybe)} ?? ${next(.integer)})';
      case 10:
        return '(${next(.integer)}, ${next(.integer)}).\$${_random.nextInt(2) + 1}';
      case 11:
        return '${next(_pick([.text, .list, .texts, .ops]))}.length';
      case 12:
        return 'note(${next(.integer)})';
      case _:
        return _element(.list) ?? _leaf(.integer);
    }
  }

  String _boolean(int depth) {
    String next(_Type type) => _expression(type, depth - 1);
    return switch (_random.nextInt(9)) {
      0 || 1 || 2 =>
        '(${next(.integer)} ${_pick(['<', '<=', '>', '>=', '==', '!='])} '
            '${next(.integer)})',
      3 => '(${next(.text)} == ${next(.text)})',
      4 => '(${next(.maybe)} == null)',
      5 => '(${next(.boolean)} ${_pick(['&&', '||'])} ${next(.boolean)})',
      6 => '!${next(.boolean)}',
      7 => '(${next(.op)} == ${next(.op)})',
      _ => '(${next(.object)} is ${_pick(['int', 'String', 'bool', 'Op'])})',
    };
  }

  /// A call to an earlier function, with an argument for each parameter.
  String _call(int depth) {
    final (:name, :parameters) = _pick(_functions);
    final arguments = [
      for (final type in parameters) _expression(type, depth - 1),
    ];
    return '$name(${arguments.join(', ')})';
  }

  String? _element(_Type list) => switch (_variable(list)) {
    null => null,
    final name => '$name[${_index(name)}]',
  };

  /// Lists are never empty.
  String _index(String list) => 'at(${_leaf(.integer)}, $list.length)';

  String _leaf(_Type type) => switch (_variable(type)) {
    final name? when _random.nextInt(4) > 0 => name,
    _ => _pick(_literals(type)),
  };

  List<String> _literals(_Type type) => type.literals;

  String? _variable(_Type type, {bool mutable = false}) {
    final names = [
      for (final v in _scope)
        if (v.type == type && (v.mutable || !mutable)) v.name,
    ];
    return names.isEmpty ? null : _pick(names);
  }

  T _pick<T>(List<T> choices) => choices[_random.nextInt(choices.length)];
}
