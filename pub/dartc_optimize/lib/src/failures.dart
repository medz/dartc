part of '../dartc_optimize.dart';

/// Whether nothing enters [body], which then does nothing.
bool _isNeverEntered(MirFunction body) =>
    body.blocks.first.definitions.isEmpty &&
    body.blocks.first.end is Unreachable;

/// Ends each path at a call of a function that is [never] entered. No choice
/// leads to a block that only comes to such an end, unless that calls something
/// before, which can throw. One reverse walk suffices, since a loop that never
/// ends is no such path.
MirFunction _withoutUnreachable(
  MirFunction body,
  bool Function(Declaration) never,
) {
  final blocks = [...body.blocks], lost = <BlockId>{};
  var changes = false;
  for (var i = blocks.length - 1; i >= 0; i--) {
    final b = blocks[i];
    final at = !b.names
        ? -1
        : b.definitions.indexWhere(
            (d) => switch (d.$2) {
              StaticCall(:final target) => never(target),
              _ => false,
            },
          );
    final end = at >= 0 ? Unreachable() : _leading(b.end, lost);
    var definitions = at < 0 ? b.definitions : b.definitions.sublist(0, at);
    if (end is Unreachable && !definitions.any((d) => d.$2.effects.calls)) {
      definitions = const [];
      lost.add(b.id);
    }
    if (identical(end, b.end) && definitions.length == b.definitions.length) {
      continue;
    }
    changes = true;
    blocks[i] = b.changed(definitions: definitions, end: end);
  }
  return changes ? body.withBlocks(_reachable(blocks)) : body;
}

/// [end] without the ways to the blocks that are [lost].
Transfer _leading(Transfer end, Set<BlockId> lost) {
  if (!end.edges.any((e) => lost.contains(e.block))) return end;
  return switch (end) {
    Branch(:final yes) when !lost.contains(yes.block) => Jump(yes),
    Branch(:final no) when !lost.contains(no.block) => Jump(no),
    Branch() || Jump() => Unreachable(),
    _ => end,
  };
}

/// Ends each path at the call that it does not return from, and marks the
/// blocks that only lead to such a call cold.
MirFunction _endFailures(MirFunction body) {
  final failures = <BlockId>{};
  var next = body.valueLimit;
  final blocks = [
    for (final b in body.blocks)
      if (failureIn(b) case final at?)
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
