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
    final entered = _withCopies(body, test.id, no.block);
    final header = entered.indexBlocks()[test.id]!;
    if (!_readsPast(entered, header, no.block)) body = entered;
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

MirFunction _withCopies(MirFunction f, BlockId header, BlockId entry) {
  var next = f.valueLimit;
  final tree = f.dominators;
  final parameters = f.indexBlocks()[header]!.parameters;
  final copies = {for (final p in parameters) p: ValueId(next++)};
  return f.withBlocks([
    for (final b in f.blocks)
      if (b.id == header)
        b.changed(
          end: b.end.mapEdges(
            (e) => e.block == entry ? Edge(entry, parameters) : e,
          ),
        )
      else if (tree.dominates(entry, b.id))
        b
            .reading((v) => copies[v] ?? v)
            .changed(parameters: b.id == entry ? [...copies.values] : null)
      else
        b,
  ]);
}

/// Whether a block that [entry] leads to without passing [test] reads what
/// [test] receives or defines.
bool _readsPast(MirFunction f, BasicBlock<MirOp> test, BlockId entry) {
  final own = {...test.parameters, for (final (v, _) in test.definitions) v};
  final blocks = f.indexBlocks();
  final seen = {test.id, entry}, pending = [entry];
  while (pending.isNotEmpty) {
    final b = blocks[pending.removeLast()]!;
    if (b.definitions.any((d) => d.$2.inputs.any(own.contains)) ||
        b.end.inputs.any(own.contains)) {
      return true;
    }
    for (final Edge(:block) in b.end.edges) {
      if (seen.add(block)) pending.add(block);
    }
  }
  return false;
}
