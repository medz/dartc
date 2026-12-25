/// A collection takes each member that it does not declare from the class that
/// makes all of its members from a few, which can copy the whole collection or
/// read it through an iterator. Once, `Set.clear` of a hash set did both.
library;

import 'dart:io';

// The public API has no member lookup.
// ignore_for_file: implementation_imports
import 'package:analyzer/src/dart/element/element.dart';
import 'package:analyzer/src/dart/element/inheritance_manager3.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

const _expected = 'test/collection_members.txt';

/// The classes whose members read a collection through its few.
const _general = {'Iterable', 'ListBase', 'MapBase', 'SetBase'};

void main() {
  test(
    'each collection takes only the reviewed members from a general class',
    () async {
      final actual = await _inherited();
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
Future<String> _inherited() async {
  final work = Directory('.dart_tool').absolute.createTempSync('members-');
  try {
    final entry = File('${work.path}/entry.dart')
      ..writeAsStringSync(
        [
          for (final name in StandardLibraries.public) "import 'dart:$name';",
          'void main() {}',
        ].join('\n'),
      );
    final program = await Program.load(
      entry.path,
      StandardLibraries.read(Directory.current.uri),
    );
    final inheritance = InheritanceManager3();
    final blocks = <String>[];
    for (final library in program.sources.standard) {
      for (final type in library.classes) {
        final isCollection = type.allSupertypes.any(
          (s) =>
              s.element.library.uri.toString() == 'dart:core' &&
              (s.element.name == 'Iterable' || s.element.name == 'Map'),
        );
        if (type.isAbstract || !isCollection) continue;
        final members = <String, List<String>>{};
        for (final name in type.interfaceMembers.keys) {
          if (name.name.startsWith('_')) continue;
          final owner = inheritance
              .getMember(type as InterfaceElementImpl, name, concrete: true)
              ?.baseElement
              .enclosingElement
              ?.name;
          if (_general.contains(owner)) {
            (members[owner!] ??= []).add(name.name);
          }
        }
        final file = type.firstFragment.libraryFragment.source.uri.path
            .split('lib/')
            .last;
        blocks.add(
          [
            '$file ${type.name}',
            for (final owner in members.keys.toList()..sort())
              ..._wrapped('  $owner:', members[owner]!..sort()),
          ].join('\n'),
        );
      }
    }
    await program.close();
    return '${(blocks..sort()).join('\n')}\n';
  } finally {
    work.deleteSync(recursive: true);
  }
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
