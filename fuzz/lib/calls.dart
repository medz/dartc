part of 'generate.dart';

/// Makes programs that call the methods of several classes, by name and as
/// function values, in loops that catch what some of the calls throw. A call
/// then follows a handler as often as another call, and what the frame holds
/// for it has to be ready on both ways.
final class _Calls(super._random) extends _Generator {
  /// What parameters and results are, made from a number and read as one.
  static const _values = [
    (type: 'int', make: '#', read: '#'),
    (type: 'double', make: '(#) / 4', read: '(# * 4).toInt()'),
    (type: 'String', make: r"'v${#}'", read: '#.length'),
    (type: 'int?', make: '((#).isEven ? null : #)', read: '(# ?? 7)'),
    (
      type: '(int, double)',
      make: '(#, (#) / 2)',
      read: r'(#.$1 + #.$2.toInt())',
    ),
    (
      type: '(String, int)',
      make: r"('q${#}', 4)",
      read: r'(#.$1.length + #.$2)',
    ),
    (type: 'List<int>', make: '<int>[#, 3]', read: '(#[0] - #[1])'),
  ];

  static String _of(String template, String value) =>
      template.replaceAll('#', value);

  @override
  String program() {
    final methods = [
      for (var i = 1 + _random.nextInt(4); i >= 0; i--)
        (
          name: 'm${_names++}',
          result: _pick(_values),
          parameters: [
            for (var i = _pick([0, 1, 1, 2, 4, 7]); i > 0; i--) _pick(_values),
          ],
        ),
    ];
    String signature(_Method m) =>
        '${m.result.type} ${m.name}'
        '(${[for (final (i, p) in m.parameters.indexed) '${p.type} a$i'].join(', ')})';
    _lines.add('abstract class Base(final int k) {');
    for (final m in methods) {
      _line('${signature(m)};');
    }
    _lines.add('}');
    final classes = _pick([2, 3, 6]);
    for (var c = 0; c < classes; c++) {
      _lines.add('final class C$c(super.k) extends Base {');
      for (final m in methods) {
        final sum = [
          'k * ${c + 1}',
          for (final (i, p) in m.parameters.indexed) _of(p.read, 'a$i'),
        ].join(' + ');
        _line('@override');
        _line('${signature(m)} {');
        if (_random.nextInt(3) == 0) _line('  if (($sum) % 4 == 1) throw $c;');
        if (_random.nextInt(3) == 0) _line('  note($c);');
        _line('  return ${_of(m.result.make, '($sum)')};');
        _line('}');
      }
      _lines.add('}');
    }
    final callers = [
      for (var i = 2 + _random.nextInt(4); i > 0; i--) _caller(_pick(methods)),
    ];
    // A loop over a list could also throw where the list changes. Here only the
    // calls can throw, so what the frame holds for them is made in the loop.
    _lines
      ..add("@pragma('vm:never-inline')")
      ..add('void each(Base b) {');
    _line('for (var n = 0; n < 4; n++) {');
    for (final call in callers) {
      _line('  try {');
      _line('    print($call);');
      _line('  } on int catch (e) {');
      _line("    print('threw \$e');");
      _line('  }');
    }
    _line('}');
    _lines
      ..add('}')
      ..add('void main() {');
    for (var i = 0; i < classes + 3; i++) {
      _line('each(C${_random.nextInt(classes)}($i));');
    }
    _line('print(state);');
    _lines.add('}');
    return '$_note${_lines.join('\n')}\n';
  }

  /// Declares a function that ends with a call of [method], and gives a call
  /// of it that `each` makes with `n` and `b`.
  String _caller(_Method method) {
    final name = 'f${_names++}', byValue = _random.nextBool();
    final type =
        '${method.result.type} Function'
        '(${method.parameters.map((p) => p.type).join(', ')})';
    final own = [for (var i = _random.nextInt(4); i > 0; i--) _pick(_values)];
    final parameters = [
      'Base b',
      if (byValue) '$type g',
      for (final (i, p) in own.indexed) '${p.type} o$i',
    ];
    final numbers = [
      'b.k',
      for (final (i, p) in own.indexed) _of(p.read, 'o$i'),
    ];
    _lines
      ..add("@pragma('vm:never-inline')")
      ..add('${method.result.type} $name(${parameters.join(', ')}) {');
    for (var i = _random.nextInt(3); i > 0; i--) {
      final x = 'x${_names++}';
      _line('final $x = note(${_pick(numbers)}) + ${_pick(numbers)};');
      numbers.add(x);
    }
    final arguments = [
      for (final p in method.parameters)
        _of(p.make, '(${_pick(numbers)} + ${_pick(numbers)})'),
    ];
    final call =
        '${byValue ? 'g' : 'b.${method.name}'}(${arguments.join(', ')})';
    if (_random.nextInt(3) == 0) {
      _line('try {');
      _line('  if (note(${_pick(numbers)}).isEven) throw 9;');
      _line('} on int {');
      _line('  note(5);');
      _line('}');
    }
    _line('return $call;');
    _lines.add('}');
    final given = [
      'b',
      if (byValue) 'b.${method.name}',
      for (final (i, p) in own.indexed) _of(p.make, '(n * ${i + 1})'),
    ];
    return '$name(${given.join(', ')})';
  }
}

typedef _Value = ({String type, String make, String read});
typedef _Method = ({String name, _Value result, List<_Value> parameters});
