@Tags(['native'])
library;

import 'package:test/test.dart';

import 'support/compile.dart';

/// Objects, also those wider than a line of the heap, stay reachable through
/// the collections a program makes, including when it collects before every
/// allocation.
void main() {
  for (final (program, objects, output) in [
    ('anchors', 'a keyed resource across nested detaches', '202\n'),
    (
      'bytes',
      'fixed byte and Boolean arrays',
      '7\n518\n7\n-1\n7\n-1\n-1\n-1\n',
    ),
    (
      'conditions',
      'live pairs across conditional evaluations',
      '-2\n3\n5\n3\n2\n4\n从2到4。\n-9223372036854775808 0 -1\n20\n',
    ),
    ('contexts', 'empty, shared and receiver contexts', '108\n16\n19\n'),
    ('events', 'active Dart finalizer attachments', '24\n'),
    ('grants', 'individual objects in the same grant', '41\n73\n'),
    ('grid', 'intersecting sets of byte flags', '0\n29\n43\n371\n1551\n'),
    (
      'layers',
      'disjoint subtrees and a retained root',
      '5\n26\n89\n278\n845\n',
    ),
    ('leases', 'native resources kept across scalar work', '202\n'),
    (
      'lengths',
      'an external count and two tails across refills',
      '3755142\n0\n',
    ),
    ('links', 'bounded chains in both field orders', '0\n0\n2114568\n'),
    ('objects', 'objects', '55692097\n'),
    ('properties', 'conditional values and weak handles', '412341\n'),
    ('renew', 'new arrays after the last owner dies', ''),
    ('scan', 'unaligned byte scans', '0\n4\n8\n9\n14\n0\n190\n'),
    ('table', 'visible marks between rows', '0\n8\n55\n449\n3286\n9471\n'),
    ('storage', 'array elements across large allocations', ''),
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
