part of '../dartc_lowering.dart';

/// Gives the body of each reference walk its own copy of what its header
/// receives. A trip to an instance that lies where it was expected can then
/// enter the body past the null test of the header.
MirFunction _walkBodies(MirFunction function) {
  // The copies change no edge, so the function's own graph stays right.
  final tree = function.dominators;
  final blocks = {for (final b in function.blocks) b.id: b};
  var next = function.valueLimit;
  for (final test in function.blocks) {
    final before = function.incoming[test.id];
    if (before == null || test.end is! Branch) continue;
    final tested = _nullTest(test);
    if (tested == null) continue;
    final (reference, _, no) = tested;
    final i = test.parameters.indexOf(reference);
    if (i < 0 || no.arguments.isNotEmpty) continue;
    if (tree.parent(no.block) != test.id) continue;
    if (!before.any((b) => _steps(b, test, i))) continue;
    if (function.readsPast(test, no.block, copied: true)) continue;
    blocks.addAll(
      function.copiesFor(test.id, no.block, next, (id) => blocks[id]!),
    );
    next += test.parameters.length;
  }
  return function.withBlocks(blocks.values);
}

/// Whether [b] goes on to [test] with a reference that it reads from the one
/// tested, parameter [i].
bool _steps(BasicBlock<MirOp> b, BasicBlock<MirOp> test, int i) =>
    b.end.edges.any(
      (e) =>
          e.block == test.id &&
          b.definitions.any(
            (d) => switch (d) {
              (final value, ReadField(:final receiver, reference: true)) =>
                receiver == test.parameters[i] && value == e.arguments[i],
              _ => false,
            },
          ),
    );
