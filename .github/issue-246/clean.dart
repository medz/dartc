import 'dart:io';

import '../../bench/answers.dart';
import '../../bench/compare.dart' show benchOrder, requireCommittedSources;
import 'applications.dart' show fresh, inputs, record;
import 'crossing.dart';
import 'observe.dart';

void main(List<String> only) {
  requireCommittedSources(Directory.current.path);
  for (final p in programs('whole')) {
    if (only.isNotEmpty && !only.contains(p.key)) continue;
    final scratch = Directory.systemTemp.createTempSync('mixed-');
    final base = '${results.path}/${p.id}';
    final file = File('${scratch.resolveSymbolicLinksSync()}/program.dart');
    try {
      for (final strict in [false, true]) {
        final arm = strict ? 'strict' : 'default';
        final name = '${p.key}-$arm-sdk';
        File('$base/$arm.dart').copySync(file.path);
        final app = (name: name, entry: file, args: p.args);
        final folder = Directory('build/clean/$name').absolute
          ..createSync(recursive: true);
        final variant = (
          owner: p.mixed && !strict ? 'mixed' : 'ssa',
          options: p.options(strict),
          answer: ExpectedOutput(p.answer),
        );
        record(inputs, {
          'name': name,
          'source': hash(file.path),
          'argv': p.args,
          'stdout': variant.answer.hash,
          'flags': variant.options,
        });
        const arms = ['dartc', 'SDK', 'control'];
        String? digest;
        for (var i = 0; i < 11; i++) {
          for (final index in benchOrder(i, 3)) {
            final actual = fresh(
              app,
              arms[index],
              i,
              folder,
              variant: variant,
            )!;
            if (index != 1) {
              digest ??= actual;
              check(digest == actual, name);
            }
          }
        }
      }
    } finally {
      scratch.deleteSync(recursive: true);
    }
  }
}
