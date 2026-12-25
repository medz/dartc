import 'dart:io';

import 'package:dartc_frontend/dartc_frontend.dart';
import 'package:dartc_ir/mir.dart' show ClassTag, MirFunction;
import 'package:dartc_ir/ssa.dart' show Unreachable;
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

/// The program [source] and the functions that the front end builds for it.
Future<(Uri, List<MirFunction>)> _build(String source) async {
  final dir = Directory.systemTemp.createTempSync('dartc-receivers-');
  addTearDown(() => dir.deleteSync(recursive: true));
  final file = File('${dir.path}/main.dart')..writeAsStringSync(source);
  final program = await Program.load(
    file.path,
    StandardLibraries.read(Directory.current.uri.resolve('../../')),
  );
  final mir = LibraryMir(
    machine: (isDarwin: true, isMobile: false, isWindows: false, isArm64: true),
    program.sources,
    entry: program.library.entryPoint!,
  );
  return (program.library.uri, [...(await mir.command()).functions]);
}

/// What the front end builds for each member of the program [source], by name.
Future<Map<String, MirFunction>> _membersOf(String source) async {
  final (library, functions) = await _build(source);
  return {
    for (final f in functions)
      if (f.declaration.library == '$library')
        f.declaration.name.split('<').first: f,
  };
}

/// Whether [f] only says that nothing enters it.
bool _isNeverEntered(MirFunction f) =>
    f.blocks.single.definitions.isEmpty && f.blocks.single.end is Unreachable;

void main() {
  test('a member that no object can enter leads to nothing', () async {
    final members = await _membersOf('''
abstract class Node { int visit(); }
final class Leaf extends Node { int visit() => 1; }
final class Branch extends Node { int visit() => Helper().help(); }
final class Helper { int help() => Branch().visit(); }
void main() { print(<Node>[Leaf()].first.visit()); }
''');
    expect(_isNeverEntered(members['Leaf.visit']!), isFalse);
    expect(_isNeverEntered(members['Branch.visit']!), isTrue);
    expect(members, isNot(contains('Helper.help')));
  });

  test('a class that only a later member makes is entered', () async {
    final members = await _membersOf('''
abstract class Node { int visit(); }
final class First extends Node { int visit() => Second().other(); }
final class Second extends Node {
  int visit() => 2;
  int other() => <Node>[Third()].first.visit();
}
final class Third extends Node { int visit() => 3; }
void main() { print(<Node>[First()].first.visit()); }
''');
    for (final name in ['First', 'Second', 'Third']) {
      expect(_isNeverEntered(members['$name.visit']!), isFalse, reason: name);
    }
  });

  test('the code of a class has no others among its receivers', () async {
    const names = ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J'];
    final classes = [
      for (final n in names) 'class $n extends Low<int> { $n() : super(1); }',
    ].join('\n');
    final objects = names.map((n) => '$n()').join(', ');
    final (_, functions) = await _build('''
abstract class Shelf<T> {
  int get room;
  int twice() => room + room;
}
class Low<T> extends Shelf<T> { final int room; Low(this.room); }
$classes
final class Empty extends Shelf<Never> { int get room => 3; }
void main() {
  final shelves = <Shelf<int>>[Low<int>(1), $objects, Empty()];
  for (final s in shelves) print(s.twice());
}
''');
    // An Empty is a Shelf<int>, but it runs the code of Shelf<Never>.
    final room = functions.singleWhere(
      (f) => f.declaration.name.contains(RegExp(r'^\*Shelf.*getter room')),
    );
    expect(
      room.blocks.expand((b) => b.definitions).map((d) => d.$2),
      everyElement(isNot(isA<ClassTag>())),
    );
  });
}
