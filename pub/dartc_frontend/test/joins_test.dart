import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:dartc_frontend/dartc_frontend.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/verify.dart';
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
    final signatures = <Declaration, int>{};
    final mir = LibraryMir(
      [library.units.single.unit],
      entry: library.element.entryPoint!,
      signatures: signatures,
    );
    final read = await mir.command().singleWhere(
      (f) => mir.declarations[f.declaration]?.name == 'read',
    );
    verifyMir(read, .frontend, signatures, structured: true);
    // Both the throw and the failed implicit cast reach the same catch.
    final (handler, slot) = [
      for (final block in read.blocks)
        if (block.end case Return(:final value)
            when block.parameters.contains(value))
          (block.id, block.parameters.indexOf(value)),
    ].single;
    final values = [
      for (final block in read.blocks)
        for (final edge in block.end.edges)
          if (edge.block == handler) edge.arguments[slot],
    ];
    expect(values, hasLength(2));
    expect(values.last, values.first);
  });
}
