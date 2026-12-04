@TestOn('mac-os')
@Tags(['native'])
@Timeout.factor(10)
library;

import 'package:test/test.dart';

import '../image/support.dart' show skipExecution;
import '../support/programs.dart';

void main() {
  test(
    'runtime names and subtype membership agree for numbered interfaces',
    () async {
      const order = [3, 0, 4, 1, 2];
      final source = StringBuffer('''
abstract interface class Root<T> {}
void show<T>(List<Object> objects) {
  var matches = 0;
  for (final object in objects) {
    matches = 2 * matches + (object is T ? 1 : 0);
  }
  print('\$T \$matches');
}
''');
      for (final i in order) {
        source.writeln('abstract class Base$i<T> implements Root<List<T>> {}');
        source.writeln('class Leaf$i<T> extends Base$i<T> {}');
      }
      source.writeln('void main() { final objects = <Object>[');
      for (final i in order.reversed) {
        source.writeln('Leaf$i<int>(), Leaf$i<String>(),');
      }
      source.writeln(']; for (final o in objects) { print(o.runtimeType); }');
      for (final i in order) {
        source.writeln(
          'show<Base$i<int>>(objects); show<Leaf$i<String>>(objects);',
        );
      }
      source.writeln(
        'show<Root<List<num>>>(objects); show<Root<List<String>>>(objects); }',
      );
      await compareGenerated(source.toString());
    },
    skip: skipExecution,
  );

  test(
    'wide supertype rows distinguish a hit without arguments from a miss',
    () async {
      const count = 260;
      final source = StringBuffer('''
class Box<T> {}
abstract interface class Missing {}
''');
      for (var i = 0; i < count; i++) {
        source.writeln('abstract interface class Marker$i {}');
        source.writeln('class Leaf$i implements Marker$i {}');
      }
      source.writeln('void main() { final values = <Object>[');
      for (var i = 0; i < count; i++) {
        source.writeln('Box<Leaf$i>(),');
      }
      source.writeln(']; var matches = 0;');
      for (var i = 0; i < count; i++) {
        source.writeln('if (values[$i] is Box<Marker$i>) matches++;');
      }
      source.writeln('print(matches); print(values.last is Box<Missing>); }');
      await compareGenerated(source.toString());
    },
    skip: skipExecution,
  );
}
