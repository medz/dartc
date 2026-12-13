@Tags(['native'])
library;

import 'package:test/test.dart';

import 'support/compile.dart';

/// Objects, also those wider than a line of the heap, stay reachable through
/// the collections a program makes, including when it collects before every
/// allocation.
void main() {
  for (final (program, objects, output) in [
    ('objects', 'objects', '55692097\n'),
    ('wide', 'objects wider than a heap line', '4614300\n'),
  ]) {
    for (final collectsAlways in [false, true]) {
      for (final optimizations in [
        const {...Optimization.values},
        const <Optimization>{},
      ]) {
        final how = [
          if (collectsAlways) 'collecting before every allocation',
          if (optimizations.isEmpty) 'without optimization',
        ];
        test(
          '$objects outlive the calls that make them'
          '${how.isEmpty ? '' : ', ${how.join(', ')}'}',
          () async => expectRuns(
            await build(
              'test/collection/$program.dart',
              options: CompileOptions(
                target: target,
                optimizations: optimizations,
                collectsAlways: collectsAlways,
              ),
            ),
            output: output,
          ),
          // Scanning the live heap at every allocation can exceed 30s on CI.
          timeout: collectsAlways ? const Timeout.factor(3) : null,
        );
      }
    }
  }
}
