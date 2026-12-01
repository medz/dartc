@TestOn('mac-os')
@Tags(['native'])
@Timeout.factor(10)
library;

import 'package:test/test.dart';

import '../image/support.dart' show skipExecution;
import '../support/programs.dart';

void main() {
  test(
    'omitted arguments take the inherited implementation defaults',
    () async {
      final (source, output) = _program();
      await checkGenerated(source, output);
    },
    skip: skipExecution,
  );
}

(String, List<String>) _program() {
  final source = StringBuffer('''
// official: SDK 3.14.0 can take defaults from abstract declarations (#61).
T viewAs<T>(T receiver) => receiver;
int digits(num? z, num? a) => (z ?? 0).toInt() * 10 + (a ?? 0).toInt();
class Base {
  int p([num? z = 1, num? a = 2]) => digits(z, a);
  int n({num? z = 1, num? a = 2}) => digits(z, a);
}
abstract class Narrow extends Base {
  int p([covariant int? z, covariant int? a = 6]);
  int n({covariant int? a = 6, covariant int? z});
}
class Inherited extends Narrow {}
class Replaced extends Narrow {
  int p([num? z = 3, num? a = 4]) => digits(z, a);
  int n({num? a = 4, num? z = 3}) => digits(z, a);
}
abstract class Last extends Replaced {
  int p([covariant int? z = 8, covariant int? a = 9]);
  int n({covariant int? z = 8, covariant int? a = 9});
}
class Leaf extends Last {}
void main() {
''');
  final output = <String>[];
  for (final (receiver, z, a) in [('Inherited', 1, 2), ('Leaf', 3, 4)]) {
    for (final view in ['Base', 'Narrow', receiver, 'dynamic']) {
      source.writeln(
        '{ final r = viewAs<$view>($receiver()); final p = r.p, n = r.n;',
      );
      for (final named in [false, true]) {
        final method = named ? 'n' : 'p';
        for (final (arguments, expected) in _calls(z, a, named: named)) {
          final call = '$method($arguments)', label = '$receiver/$view.$call';
          source.writeln("print(('$label', r.$call, $call));");
          output.add('($label, $expected, $expected)');
        }
      }
      source.writeln('}');
    }
  }
  return ('$source}', output);
}

Iterable<(String, int)> _calls(int z, int a, {required bool named}) sync* {
  for (final (first, tens) in [('', z), ('null', 0), ('7', 7)]) {
    for (final (second, units) in [('', a), ('null', 0), ('5', 5)]) {
      if (!named && first.isEmpty && second.isNotEmpty) continue;
      final arguments = [
        if (first.isNotEmpty) named ? 'z: $first' : first,
        if (second.isNotEmpty) named ? 'a: $second' : second,
      ];
      final expected = 10 * tens + units;
      yield (arguments.join(', '), expected);
      if (named && arguments.length == 2) {
        yield (arguments.reversed.join(', '), expected);
      }
    }
  }
}
