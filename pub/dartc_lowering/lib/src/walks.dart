part of '../dartc_lowering.dart';

/// Gives the body of each reference walk its own copy of what its header
/// receives. A trip to an instance that lies where it was expected can then
/// enter the body past the null test of the header.
MirFunction _walkBodies(MirFunction function) {
  var body = function;
  for (final test in function.blocks) {
    final tested = _nullTest(test);
    if (tested == null) continue;
    final (reference, _, no) = tested;
    final i = test.parameters.indexOf(reference);
    if (i < 0 || no.arguments.isNotEmpty) continue;
    if (body.dominators.parent(no.block) != test.id) continue;
    if (!function.blocks.any((b) => _steps(b, test, i))) continue;
    final entered = body.withCopies(test.id, no.block);
    final header = entered.blockTable[test.id]!;
    if (!entered.readsPast(header, no.block)) body = entered;
  }
  return body;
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
