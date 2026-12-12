@Tags(['native'])
library;

import 'package:test/test.dart';

import 'support/compile.dart';

/// Objects that the existing compiler makes cross into functions that `pub/`
/// builds, and come back.
void main() {
  for (final optimizations in [
    const {...Optimization.values},
    const <Optimization>{},
  ]) {
    test('objects cross between the two compilers'
        '${optimizations.isEmpty ? ', without optimization' : ''}', () async {
      final executable = await buildMixed('test/crossing/objects.dart', const {
        'area',
        'side',
        'larger',
        'second',
      }, options: CompileOptions(target: target, optimizations: optimizations));
      await expectRuns(executable, output: '616686296\n');
    });
  }
}
