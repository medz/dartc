import 'dart:io';

import 'package:dartc_frontend/dartc_frontend.dart';
import 'package:dartc_ir/mir.dart' show MirFunction;
import 'package:dartc_ir/ssa.dart' show Unreachable;
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

/// What the front end builds for each member of the program [source], by name.
Future<Map<String, MirFunction>> _membersOf(String source) async {
  final dir = Directory.systemTemp.createTempSync('dartc-receivers-');
  addTearDown(() => dir.deleteSync(recursive: true));
  final file = File('${dir.path}/main.dart')..writeAsStringSync(source);
  final program = await Program.load(
    file.path,
    StandardLibraries.read(Directory.current.uri.resolve('../../')),
  );
  final mir = LibraryMir(
    machine: (isDarwin: true, isMobile: false, isWindows: false, isArm64: true),
    program.units,
    entry: program.library.entryPoint!,
    standard: program.standard,
  );
  return {
    await for (final f in mir.command())
      if (f.declaration.library == '${program.library.uri}')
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
}
