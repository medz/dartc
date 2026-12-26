import 'package:dartc_ir/mir.dart' show MirFunction, StaticCall;
import 'package:dartc_ir/ssa.dart' show Branch;
import 'package:test/test.dart';

import 'support/build.dart';

/// What the front end builds for the function `chosen` of [source].
Future<MirFunction> _chosen(String source) async {
  final (:library, facts: _, :functions) = await build(source);
  return functions.singleWhere(
    (f) =>
        f.declaration.library == library &&
        f.declaration.name.split('<').first == 'chosen',
  );
}

List<String> _calls(MirFunction f) => [
  for (final block in f.blocks)
    for (final (_, op) in block.definitions)
      if (op case StaticCall(:final target)) target.name.split('<').first,
];

int _branches(MirFunction f) =>
    f.blocks.where((block) => block.end is Branch).length;

void main() {
  for (final (shape, chosen) in [
    (
      'an expression',
      '''
int chosen(String text) => switch (text) {
  'one' => 1, 'two' || 'zwei' => 2, 'three' => 3, _ => 0,
};''',
    ),
    (
      'a statement',
      '''
int chosen(String text) {
  switch (text) {
    case 'one': return 1;
    case 'two' || 'zwei': return 2;
    case 'three': return 3;
    default: return 0;
  }
}''',
    ),
  ]) {
    test('$shape looks once for the case of a text', () async {
      final f = await _chosen('''
$chosen
void main(List<String> all) { print(all.map(chosen)); }
''');
      expect(_calls(f), ['_placeAmong']);
    });
  }

  test('an expression halves the values of an enum', () async {
    final names = [for (var i = 0; i < 16; i++) 'v$i'];
    final f = await _chosen('''
enum Many { ${names.join(', ')} }
int chosen(Many value) => switch (value) {
  ${[for (final (i, n) in names.indexed) '.$n => ${i * i + 7}'].join(', ')},
};
void main() { print(Many.values.map(chosen)); }
''');
    expect(_calls(f), isEmpty);
    // One between each two values, and none that asks for a last one.
    expect(_branches(f), 15);
  });

  test('a case with a guard is tried in its order', () async {
    final f = await _chosen('''
int chosen(String text) => switch (text) {
  'one' when all.isEmpty => 1, 'one' => 2, 'two' => 3, 'three' => 4, _ => 0,
};
final all = <String>[];
void main(List<String> texts) { print(texts.map(chosen)); }
''');
    expect(_calls(f), isNot(contains('_placeAmong')));
  });
}
