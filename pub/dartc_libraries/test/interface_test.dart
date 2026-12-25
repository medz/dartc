import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/diagnostic/diagnostic.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

import 'support/interface.dart';
import 'support/session.dart';

void main() {
  final session = openLibraries();

  for (final name in StandardLibraries.public) {
    test('dart:$name declares what interface/$name.txt promises', () async {
      final declared = linesOf(await session.standard(name));
      expect(
        differences(interfaceOf(name).readAsLinesSync(), declared),
        isEmpty,
        reason: 'If this is meant, run dart run test/interface.dart.',
      );
    });

    test('dart:$name has no static errors', () async {
      final library = await session.getResolvedLibraryByElement(
        await session.standard(name),
      ) as ResolvedLibraryResult;
      expect([
        for (final unit in library.units)
          for (final found in unit.diagnostics)
            if (found.severity == Severity.error)
              '${unit.path}:'
                  '${unit.lineInfo.getLocation(found.offset)}: ${found.message}',
      ], isEmpty);
    });
  }
}
