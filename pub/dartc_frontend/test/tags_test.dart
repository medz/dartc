import 'dart:io';

import 'package:dartc_frontend/dartc_frontend.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/program.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

const _program = '''
import 'dart:collection';
abstract class Shape<T> { const Shape(); String get name; }
class Dot<T> extends Shape<T> { const Dot(); String get name => 'dot'; }
class Line<T> extends Shape<T> { const Line(); String get name => 'line'; }
class Ring<T> extends Shape<T> { const Ring(); String get name => 'ring'; }
class Cube<T> extends Shape<T> { const Cube(); String get name => 'cube'; }
class Cone<T> extends Shape<T> { const Cone(); String get name => 'cone'; }
Object? walked(List<Object?> all) {
  for (final one in all) return one;
  return null;
}
Iterable<Object> all<T>(T value) sync* {
  yield <T>[value];
  yield () => value;
  yield {value};
  yield (T other) => other;
  yield {value: value};
  yield* [Dot<T>(), Line<T>(), Ring<T>(), Cube<T>(), Cone<T>()];
}
void main() {
  walked(<num?>[1]);
  walked(UnmodifiableListView(<num?>[1]));
  walked(<bool?>[true]);
  walked(UnmodifiableListView(<bool?>[true]));
  walked(<Object>['a']);
  walked(UnmodifiableListView(<Object>['a']));
  const Object kept = Dot<num>();
  for (final Object v in [...all(1), ...all('a'), ...all(1.5), kept]) {
    print(switch (v) {
      Iterable<int>() => 'ints',
      Map() => 'map',
      Function() => 'function',
      Shape(:final name) => name,
      _ => '\$v',
    });
  }
}
''';

void main() {
  late final ProgramFacts facts;
  late final Set<int> made;
  late final List<ScalarOp> numbers;
  late final List<FunctionTable> tables;
  late final List<MirFunction> functions;

  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('dartc-tags-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/main.dart')..writeAsStringSync(_program);
    final program = await Program.load(
      file.path,
      StandardLibraries.read(Directory.current.uri.resolve('../../')),
    );
    final mir = LibraryMir(
      machine: (
        isDarwin: true,
        isMobile: false,
        isWindows: false,
        isArm64: true,
      ),
      program.sources,
      entry: program.library.entryPoint!,
    );
    final handedOver = await mir.command();
    facts = handedOver.facts;
    functions = handedOver.functions.toList();
    final ops = [
      for (final f in functions)
        for (final b in f.blocks)
          for (final (_, op) in b.definitions) op,
    ];
    made = {for (final op in ops.whereType<NewInstance>()) ?op.classTag};
    numbers = [...ops.whereType<IntLiteral>()];
    tables = [...ops.whereType<FunctionTable>()];
  });

  test('no number is left from before all classes were known', () {
    expect(made, isNotEmpty);
    expect(facts.layouts.keys, containsAll(made));
    expect({for (final n in numbers) n.runtimeType}, {IntLiteral});
    // The libraries declare some hundred classes, and few others come up.
    for (final tag in [
      ...facts.layouts.keys,
      ...facts.constants.values.map((c) => c.tag),
      ...tables.map((t) => t.places.last),
    ]) {
      expect(tag, lessThan(1000));
    }
  });

  test('a table has a function at the tag of each class that it is for', () {
    final tags = {
      ...facts.layouts.keys,
      ...facts.constants.values.map((c) => c.tag),
    };
    expect(tables, isNotEmpty);
    expect(tags, containsAll({for (final t in tables) ...t.places}));
  });

  test('one range has the lists of the libraries that hold objects', () {
    final walk = functions.singleWhere(
      (f) => f.declaration.name.startsWith('_startWalk[_]'),
    );
    final ops = walk.blocks.expand((b) => b.definitions).map((d) => d.$2);
    expect([...ops.whereType<IntBelow>()], hasLength(1));
  });

  test('one range has all generic maps', () {
    final test = functions.singleWhere(
      (f) => f.declaration.name.startsWith('is Map<'),
    );
    final ops = test.blocks.expand((b) => b.definitions).map((d) => d.$2);
    expect([...ops.whereType<IntBelow>()], hasLength(1));
    expect(ops.whereType<WordEquals>(), isEmpty);
  });
}
