/// A collection takes each member that it does not declare from the class that
/// makes all of its members from a few, which can copy the whole collection or
/// read it through an iterator. Once, `Set.clear` of a hash set did both.
library;

import 'dart:io';

import 'package:dartc_analysis/dartc_analysis.dart' hide Program;
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

const _expected = 'test/collection_members.txt';

/// The classes whose members read a collection through its few.
const _general = {'Iterable', 'ListBase', 'MapBase', 'SetBase'};

void main() {
  test(
    'each collection takes only the reviewed members from a general class',
    () {
      final actual = _inherited();
      if (Platform.environment['UPDATE_COLLECTION_MEMBERS'] == '1') {
        File(_expected).writeAsStringSync(actual);
      }
      expect(
        actual,
        File(_expected).readAsStringSync().replaceAll('\r\n', '\n'),
        reason:
            'Look whether a class should have these members of its own. Then '
            'write $_expected again with UPDATE_COLLECTION_MEMBERS=1.',
      );
    },
  );
}

/// The public members that each concrete collection of the `dart:` libraries
/// takes from a general class, as the text of [_expected].
String _inherited() {
  final work = Directory('.dart_tool').absolute.createTempSync('members-');
  try {
    final entry = File('${work.path}/entry.dart')
      ..writeAsStringSync(
        [
          for (final name in StandardLibraries.public) "import 'dart:$name';",
          'void main() {}',
        ].join('\n'),
      );
    final program = Program.load(
      entry.path,
      StandardLibraries.read(Directory.current.uri),
    );
    final blocks = [
      for (final library in program.tables.libraries.all)
        if (library.isSystem)
          for (final id in program.tables.declarations.inside(library.id))
            ?_block(program, ClassId(id.index)),
    ];
    return '${(blocks..sort()).join('\n')}\n';
  } finally {
    work.deleteSync(recursive: true);
  }
}

/// The text for the class [type], or null if it is no concrete collection.
String? _block(Program program, ClassId type) {
  final declarations = program.tables.declarations;
  String nameOf(DeclarationId id) =>
      program.tables.names.text(declarations.name(id));
  if (!declarations.kind(type).isClass || declarations.isAbstractClass(type)) {
    return null;
  }
  final above = [
    for (final other in program.tables.headers.supertypesOf(type))
      program.tables.types.classOf(other),
  ];
  if (!above.map(nameOf).any(const {'Iterable', 'Map'}.contains)) return null;
  final members = <String, Set<String>>{};
  for (final member in [type, ...above].expand(declarations.inside)) {
    final name = nameOf(member);
    if (declarations.isStatic(member) || name.startsWith('_')) continue;
    for (final (slot, end) in const [(Slot.get, ''), (Slot.set, '=')]) {
      final found = program.tables.members.findImplementation(
        type,
        declarations.keyOf(
          declarations.name(member),
          declarations.libraryOf(type),
          slot,
        ),
      );
      if (found == DeclarationId.none) continue;
      final owner = nameOf(declarations.ownerOf(found));
      if (_general.contains(owner)) (members[owner] ??= {}).add('$name$end');
    }
  }
  final path = program.positionAt(declarations.fileOf(type), 0).path;
  return [
    '${path.split('dartc_libraries/').last} ${nameOf(type)}',
    for (final owner in members.keys.toList()..sort())
      ..._wrapped('  $owner:', members[owner]!.toList()..sort()),
  ].join('\n');
}

/// [words] after [start], in lines of at most 80 characters.
List<String> _wrapped(String start, List<String> words) {
  final lines = [start];
  for (final word in words) {
    if (lines.last.length + word.length + 1 > 80) lines.add('   ');
    lines.last = '${lines.last} $word';
  }
  return lines;
}
