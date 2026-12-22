part of '../dartc_optimize.dart';

/// Ends each path at the call that it does not return from, and marks the
/// blocks that only lead to such a call cold. No call to one of [failing]
/// returns either.
MirFunction _endFailures(
  MirFunction body, [
  Set<Declaration> failing = const {},
]) {
  final failures = <BlockId>{};
  var next = body.valueLimit;
  final blocks = [
    for (final b in body.blocks)
      if (_failureIn(b, failing) case final at?)
        () {
          failures.add(b.id);
          final last = b.definitions[at].$1;
          final definitions = b.definitions.take(at + 1).toList();
          if (!body.signature.returnsLanes) {
            return b.changed(definitions: definitions, end: Return(last));
          }
          final zero = ValueId(next++), record = ValueId(next++);
          return b.changed(
            definitions: [
              ...definitions,
              (zero, IntLiteral(0)),
              (
                record,
                ConstructRecord([
                  for (final _ in body.signature.resultLanes) zero,
                ]),
              ),
            ],
            end: Return(record),
          );
        }()
      else
        b,
  ];
  if (failures.isEmpty) return body;
  _cool(blocks, failures);
  return body.withBlocks(_reachable(blocks));
}

int? _failureIn(BasicBlock<MirOp> b, Set<Declaration> failing) {
  final at = b.definitions.indexWhere(
    (d) => switch (d.$2) {
      StaticCall(:final target) =>
        (endings.contains(target) || failing.contains(target)) &&
            !b.catches(d.$1),
      _ => false,
    },
  );
  return at < 0 ? null : at;
}

/// A block belongs to the diagnostic only if all its continuations do. One
/// reverse walk suffices, leaving any back edge at its original temperature.
void _cool(List<BasicBlock<MirOp>> blocks, Set<BlockId> failures) {
  for (var i = blocks.length - 1; i > 0; i--) {
    final b = blocks[i];
    if (failures.contains(b.id) ||
        b.end is! Return &&
            b.end.edges.every((e) => failures.contains(e.block))) {
      failures.add(b.id);
      blocks[i] = b.changed(cold: true);
    }
  }
}
