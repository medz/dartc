import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:dartc_frontend/dartc_frontend.dart';
import 'package:dartc_ir/mir.dart' show IntLiteral;
import 'package:dartc_ir/ssa.dart';
import 'package:test/test.dart';

void main() {
  test('a handler receives the last completed write on each edge', () async {
    final dir = Directory.systemTemp.createTempSync('dartc-joins-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/main.dart')
      ..writeAsStringSync('''
int read(bool write, dynamic next) {
  var value = 11;
  try {
    if ((write && (value = 23) > 0) || identical((1,), throw 7)) {
      value = next;
    }
  } catch (_) {
    return value;
  }
  return 0;
}
void main() { print(read(false, 'x')); }
''');
    final contexts = AnalysisContextCollection(includedPaths: [file.path]);
    addTearDown(contexts.dispose);
    final session = contexts.contextFor(file.path).currentSession;
    final library = (await LibraryResolver(session).resolve(file.path))!.first;
    final mir = LibraryMir([
      library.units.single.unit,
    ], entry: library.element.entryPoint!);
    final read = await mir.command().singleWhere(
      (f) => mir.declarations[f.declaration]?.name == 'read',
    );

    List<ValueId> incoming(ValueId parameter) {
      final join = read.blocks.singleWhere(
        (b) => b.parameters.contains(parameter),
      );
      final slot = join.parameters.indexOf(parameter);
      return [
        for (final block in read.blocks)
          for (final edge in block.end.edges)
            if (edge.block == join.id) edge.arguments[slot],
      ];
    }

    // Both the throw and the failed implicit cast reach the same catch.
    final returned = [
      for (final block in read.blocks)
        if (block.end case Return(:final value)
            when block.parameters.contains(value))
          value,
    ].single;
    final values = incoming(returned);
    expect(values, hasLength(2));
    expect(values.last, values.first);
    // The short circuit keeps 11. Only a completed write supplies 23.
    final definitions = read.indexDefinitions();
    expect([
      for (final id in incoming(values.first))
        (definitions[id] as IntLiteral).value,
    ], unorderedEquals([11, 23]));
  });
}
