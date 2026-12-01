@TestOn('mac-os')
@Tags(['native'])
@Timeout.factor(10)
library;

import 'package:test/test.dart';

import '../image/support.dart' show skipExecution;
import '../support/programs.dart';

void main() {
  test(
    'instantiating through a narrower type preserves argument forwarding',
    () => compareGenerated(_program()),
    skip: skipExecution,
  );
}

/// Every ordered subset, including the empty list.
Iterable<List<String>> _orders(List<String> names) sync* {
  yield [];
  for (final name in names) {
    for (final rest in _orders([...names]..remove(name))) {
      yield [name, ...rest];
    }
  }
}

String _program() {
  const names = ['z', 'a', 'm'];
  final source = StringBuffer(r'''
int encode<T>(int z, int a, int m) =>
    (T == int ? 1000 : 2000) + 100 * z + 10 * a + m;
int named<T>({int z = 1, int a = 2, int m = 3}) => encode<T>(z, a, m);
int positional<T>(int head, [int z = 1, int a = 2, int m = 3]) =>
    head + encode<T>(z, a, m);
int other<T>({int other = 0}) => other;
dynamic bindOther(int Function<T>() f) => f<String>;
class Pair<T> {
  final int value;
  Pair({int z = 1, int a = 2}) : value = 10 * z + a;
  static int make({int z = 1, int a = 2}) => 10 * z + a;
}
typedef Nested<T> = Pair<List<T>>;
''');
  final main = StringBuffer();
  for (var mask = 0; mask < 1 << names.length; mask++) {
    final fields = [
      for (final (i, name) in names.indexed)
        if (mask & (1 << i) != 0) 'int $name',
    ];
    final shape = fields.isEmpty ? '' : '{${fields.join(', ')}}';
    source.writeln(
      'void n$mask<T>(int Function<U>($shape) f) => checkN<T>(f<T>);',
    );
    main.writeln('n$mask<int>(named); n$mask<String>(named);');
  }
  for (var width = 0; width <= names.length; width++) {
    final opt = List.filled(width, 'int').join(', ');
    final shape = width == 0 ? 'int' : 'int, [$opt]';
    source.writeln(
      'void p$width<T>(int Function<U>($shape) f) => checkP<T>(f<T>);',
    );
    main.writeln('p$width<int>(positional); p$width<String>(positional);');
  }
  _check(source, 'N', 'int Function({int z, int a, int m})', 'named', [
    for (final order in _orders(names))
      (
        [for (final n in order) '$n: ${4 + names.indexOf(n)}'].join(', '),
        123 +
            (order.contains('z') ? 300 : 0) +
            (order.contains('a') ? 30 : 0) +
            (order.contains('m') ? 3 : 0),
      ),
  ], 'other: 9');
  _check(source, 'P', 'int Function(int, [int, int, int])', 'positional', [
    for (final (n, expected) in [133, 433, 463, 466].indexed)
      (
        [
          10,
          ...[4, 5, 6].take(n),
        ].join(', '),
        expected,
      ),
  ], '10, 4, 5, 6, 7');
  return '''
${source}void main() {
${main}if (bindOther(other)(other: 9) != 9) throw StateError('other');
final dynamic make = Pair.make, create = Nested.new;
if (make(z: 4) != 42 || create<int>(a: 5).value != 15) {
  throw StateError('static or constructor tear-off');
}
}''';
}

void _check(
  StringBuffer source,
  String kind,
  String type,
  String target,
  Iterable<(String, int)> calls,
  String bad,
) {
  source.writeln('void check$kind<T>(Object f) {');
  source.writeln(
    "if (f is! $type) throw StateError('runtime type of $target');",
  );
  source.writeln('final dynamic d = f; final base = T == int ? 1000 : 2000;');
  for (final (args, expected) in calls) {
    source.writeln('''
if ($target<T>($args) != base + $expected ||
  f($args) != base + $expected || d($args) != base + $expected) {
throw StateError('$target($args) with \$T');
}''');
  }
  source.writeln('''
try {
d($bad);
throw StateError('$target accepted $bad');
} on NoSuchMethodError {}
print('$target \$T');
}''');
}
