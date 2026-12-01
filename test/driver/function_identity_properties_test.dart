@TestOn('mac-os')
@Tags(['native'])
@Timeout.factor(10)
library;

import 'package:test/test.dart';

import '../image/support.dart' show skipExecution;
import '../support/programs.dart';

void main() {
  test(
    'constructor identity follows the alias declaration and all type arguments',
    () async {
      await compareGenerated(_constructors());
    },
    skip: skipExecution,
  );
  test(
    'named parameter order affects display and preserves the type',
    () async {
      final (source, output) = _functionTypes();
      await checkGenerated(source, output);
    },
    skip: skipExecution,
  );
}

String _constructors() {
  final source = StringBuffer('''
class Pair<A extends num, B extends num> {
  final A? first;
  final B? last;
  Pair({this.last, this.first});
}
''');
  var count = 0;
  for (final left in ['X', 'Y']) {
    for (final right in ['X', 'Y']) {
      for (final bound in ['num', 'int']) {
        for (final extra in [false, true]) {
          source.write(_alias(count++, left, right, bound, extra));
        }
      }
    }
  }
  source.writeln('void main() {');
  for (var i = 0; i < count; i++) {
    source.writeln('case$i();');
  }
  source.writeln('}');
  return source.toString();
}

String _alias(int i, String left, String right, String bound, bool extra) {
  final parameters = 'X extends $bound, Y extends num${extra ? ', Z' : ''}';
  final actual = 'int, double${extra ? ', String' : ''}';
  final expansion = 'Pair<$left, $right>';
  final created = expansion.replaceAll('X', 'int').replaceAll('Y', 'double');
  final proper = left == 'X' && right == 'Y' && bound == 'num' && !extra;
  final first = left == 'X' ? '1' : '1.5';
  final last = right == 'X' ? '2' : '2.5';
  final wrong = left == 'X' ? '1.5' : '1';
  String renamed(String text) =>
      text.replaceAll('X', 'S').replaceAll('Y', 'T').replaceAll('Z', 'U');
  return '''
typedef A$i<$parameters> = $expansion;
typedef B$i<${renamed(parameters)}> = ${renamed(expansion)};
void case$i() {
  const generic = A$i.new;
  const specialized = generic<$actual>;
  final runtime = generic;
  final dynamic call = generic;
  final pair = call<$actual>(first: $first, last: $last);
  if (pair.first != $first || pair.last != $last) throw StateError('slots of A$i');
  try {
    call<$actual>(first: $wrong);
    throw StateError('A$i accepted the wrong first argument');
  } on TypeError {}
  final observed = (
    generic == Pair.new, identical(generic, B$i.new),
    identical(A$i<$actual>.new, $created.new),
    specialized == $created.new, specialized == (runtime<$actual>),
    specialized().runtimeType == $created,
    ${extra ? 'specialized != (generic<int, double, bool>)' : 'true'}
  );
  if (observed != ($proper, $proper, true, $proper, true, true, true)) {
    throw StateError('A$i<$parameters> = $expansion: \$observed');
  }
  print('A$i');
}
''';
}

(String, List<String>) _functionTypes() {
  const fields = {'a': 'int', 'b': 'required String', 'c': 'bool'};
  String parameter(String name) => switch (name) {
    'a' => 'int a = 0',
    'b' => 'required String b',
    _ => 'bool c = true',
  };
  final orders = [
    for (final a in fields.keys)
      for (final b in fields.keys.where((b) => a != b))
        [a, b, fields.keys.singleWhere((c) => c != a && c != b)],
  ];
  final source = StringBuffer('''
// official: Dart 3.14 distinguishes permutations of named parameters (#60).
typedef Canonical = void Function({int a, required String b, bool c});
typedef DifferentType = void Function({int a, required Object b, bool c});
typedef DifferentRequired = void Function({int a, String b, bool c});
''');
  final body = StringBuffer(), output = <String>[];
  for (final (i, order) in orders.indexed) {
    final names = [for (final name in order) '${fields[name]} $name']
        .join(', ');
    source.writeln('void f$i({${order.map(parameter).join(', ')}}) {}');
    source.writeln('typedef F$i = void Function({$names});');
    body.writeln('''
  print(f$i.runtimeType);
  print(F$i);
  print((f$i.runtimeType == F$i, F$i == Canonical,
    {Canonical: true}[f$i.runtimeType], f$i.runtimeType.hashCode == (F$i).hashCode,
    f$i.runtimeType == DifferentType, f$i.runtimeType == DifferentRequired));
''');
    output.addAll([
      '({$names}) => void',
      '({int a, required String b, bool c}) => void',
      '(true, true, true, true, false, false)',
    ]);
  }
  return ('${source}void main() {\n$body}', output);
}
