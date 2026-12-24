part of '../dartc_lowering.dart';

/// Whether arithmetic of doubles gives the result, or null where neither
/// that nor arithmetic of integers does.
bool? _isFloating(WordOp? op) => switch (op) {
  BinaryF64() || SignedI64ToF64() => true,
  AddI64() || SubI64() || MulI64() || AndI64() || OrI64() => false,
  _ => null,
};

/// Gives a number that a loop carries, an integer on one path and a double on
/// another, a second parameter that arithmetic of doubles reads. It has the
/// same bits, so each kind of register can hold them, and a trip waits for no
/// move between the two.
List<BasicBlock<WordOp>> _carryBoth(
  List<BasicBlock<WordOp>> blocks,
  ValueId Function() fresh,
) {
  final read = {
    for (final b in blocks)
      for (final (_, op) in b.definitions)
        if (op is BinaryF64) ...op.inputs,
  };
  final carried = [
    for (final b in blocks.skip(1)) ...b.parameters.where(read.contains),
  ];
  if (carried.isEmpty) return blocks;
  final ops = {
    for (final b in blocks)
      for (final (id, op) in b.definitions) id: op,
  };
  final parameters = {for (final b in blocks.skip(1)) b.id: b.parameters};
  final given = <ValueId, List<ValueId>>{};
  for (final b in blocks) {
    for (final edge in b.end.edges) {
      for (final (i, p) in parameters[edge.block]!.indexed) {
        (given[p] ??= []).add(edge.arguments[i]);
      }
    }
  }
  final second = <ValueId, ValueId>{};
  for (final p in carried) {
    if (second.containsKey(p)) continue;
    for (final v in _numberWeb(p, given, ops)) {
      second[v] ??= fresh();
    }
  }
  if (second.isEmpty) return blocks;
  Edge both(Edge edge) => Edge(edge.block, [
    ...edge.arguments,
    for (final (i, p) in parameters[edge.block]!.indexed)
      if (second.containsKey(p)) second[edge.arguments[i]] ?? edge.arguments[i],
  ]);
  return [
    for (final b in blocks)
      BasicBlock(
        b.id,
        [...b.parameters, for (final p in b.parameters) ?second[p]],
        [
          for (final (id, op) in b.definitions)
            (
              id,
              switch (op) {
                BinaryF64(:final operation, :final left, :final right) =>
                  BinaryF64(
                    operation,
                    second[left] ?? left,
                    second[right] ?? right,
                  ),
                _ => op,
              },
            ),
        ],
        b.end.mapEdges(both),
        cold: b.cold,
      ),
  ];
}

/// The parameters that pass their values on to [parameter], with itself, if
/// arithmetic of both kinds that reads one of them gives such a value.
Set<ValueId> _numberWeb(
  ValueId parameter,
  Map<ValueId, List<ValueId>> given,
  Map<ValueId, WordOp> ops,
) {
  final web = {parameter}, pending = [parameter], results = <WordOp>[];
  while (pending.isNotEmpty) {
    for (final v in given[pending.removeLast()]!) {
      if (given.containsKey(v)) {
        if (web.add(v)) pending.add(v);
      } else {
        results.addAll(switch (ops[v]) {
          SelectI64(:final ifTrue, :final ifFalse) => [
            ?ops[ifTrue],
            ?ops[ifFalse],
          ],
          final op => [?op],
        });
      }
    }
  }
  final kinds = {
    for (final op in results)
      if (op.inputs.any(web.contains)) ?_isFloating(op),
  };
  return kinds.length == 2 ? web : const {};
}
