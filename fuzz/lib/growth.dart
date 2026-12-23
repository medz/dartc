part of 'generate.dart';

/// Makes small programs of functions that grow lists of objects and ask them
/// only after. Little else in them is alive across a call, so what the
/// collector has to know about the services that grow storage does not hide
/// behind what it knows about the rest of the program.
final class _Growth(super._random) extends _Generator {
  static const _cells = '''
final class Cell(final int value);
final class Link(final int value, final Cell cell);
''';

  /// The elements that lists have, made from the length and read as a number.
  static const _elements = [
    (type: 'Cell', value: 'Cell(#)', read: 'e.value'),
    (type: 'Link', value: 'Link(k, Cell(#))', read: 'e.value ^ e.cell.value'),
    (type: 'String', value: r"'<${#}>'", read: 'e.length'),
    (type: 'List<int>', value: '<int>[#, k]', read: 'e[0] - e[1]'),
    (type: 'Object?', value: 'Cell(#)', read: 'e is Cell ? e.value : 1'),
  ];

  @override
  String program() {
    final names = [for (var i = _random.nextInt(2); i >= 0; i--) _growing()];
    _lines.add('void main() {');
    for (final name in names) {
      _line('print($name(${_pick([5, 17, 40, 130])}, ${_leaf(.integer)}));');
    }
    _lines.add('}');
    return '$_cells${_lines.join('\n')}\n';
  }

  /// A function that grows lists to `n` elements, which `k` tells apart.
  String _growing() {
    final name = 'f${_names++}';
    _lines.add('int $name(int n, int k) {');
    _line('var total = 0;');
    final lists = [
      for (var i = _random.nextInt(3); i >= 0; i--)
        (name: 'v${_names++}', element: _pick(_elements)),
    ];
    for (final (:name, :element) in lists) {
      _line('final $name = <${element.type}>[];');
    }
    for (var i = 1 + _random.nextInt(4); i > 0; i--) {
      final (:name, :element) = _pick(lists);
      _line(_grow(name, element.value));
      if (_random.nextInt(3) == 0) {
        _line('if ($name.length > 3) $name.length = 3;');
      }
    }
    for (final (:name, :element) in lists) {
      _line('for (final e in $name) total = total * 31 + (${element.read});');
    }
    _line('return total;');
    _lines.add('}');
    return name;
  }

  String _grow(String list, String element) {
    String of(String number) =>
        '$list.add(${element.replaceAll('#', number)});';
    return switch (_random.nextInt(3)) {
      0 => 'while ($list.length < n) ${of('$list.length')}',
      1 => 'for (var i = 0; i < n; i++) ${of('i * k')}',
      _ => 'for (var i = n; i > 0; i -= 2) { ${of('i')} ${of('k')} }',
    };
  }
}
