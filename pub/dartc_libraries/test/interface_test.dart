import 'package:dartc_analysis/dartc_analysis.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

import 'support/interface.dart';
import 'support/session.dart';

void main() {
  final program = openLibraries();
  final interfaces = Interfaces(program);
  final checks = Checks(program);

  for (final name in StandardLibraries.public) {
    test('dart:$name declares what interface/$name.txt promises', () {
      final declared = interfaces.linesOf(program.standard(name));
      expect(
        differences(interfaceOf(name).readAsLinesSync(), declared),
        isEmpty,
        reason: 'If this is meant, run dart run test/interface.dart.',
      );
    });
  }

  test('the libraries have no static errors', () {
    expect([
      for (final library in program.libraries.all)
        if (library.isSystem)
          for (final ProgramFailure(:source, :offset, :message)
              in checks.failuresIn(library))
            '$source:$offset: $message',
    ], isEmpty);
  });
}
