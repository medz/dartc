part of '../dartc_lowering.dart';

/// A branch or a choice on a comparison being zero tests the comparison
/// itself with its arms swapped, so a target can use the flags the comparison
/// sets instead of materializing it first. `a <= b` arrives as `!(b < a)`.
List<BasicBlock<WordOp>> _testsOfComparisons(
  List<BasicBlock<WordOp>> blocks,
  int limit,
) {
  final uses = Int32List(limit), ops = ValueTable<WordOp>(limit);
  for (final block in blocks) {
    for (final (_, op) in block.definitions) {
      for (final v in op.inputs) {
        uses[v.index]++;
      }
    }
    for (final v in block.end.inputs) {
      uses[v.index]++;
    }
  }
  return [for (final block in blocks) _swapped(block, uses, ops)];
}

/// [ops] has only the operations of [block] while this lasts.
BasicBlock<WordOp> _swapped(
  BasicBlock<WordOp> block,
  Int32List uses,
  ValueTable<WordOp> ops,
) {
  for (final (id, op) in block.definitions) {
    ops[id] = op;
  }
  final unused = <ValueId>{};

  /// The comparison that the only use of [condition] tests for being zero.
  ValueId? negated(ValueId condition) {
    if (uses[condition.index] != 1) return null;
    if (ops[condition] case EqualI64(:final left, :final right)) {
      final (tested, zero) = switch ((ops[left], ops[right])) {
        (_, ConstI64(bits: 0)) => (left, right),
        (ConstI64(bits: 0), _) => (right, left),
        _ => (null, null),
      };
      if (tested != null && ops[tested] is Comparison) {
        unused.add(condition);
        if (uses[zero!.index] == 1) unused.add(zero);
        return tested;
      }
    }
    return null;
  }

  final definitions = [
    for (final (id, op) in block.definitions)
      if (op case SelectI64(:final condition, :final ifTrue, :final ifFalse))
        (
          id,
          switch (negated(condition)) {
            final tested? => SelectI64(tested, ifFalse, ifTrue),
            null => op,
          },
        )
      else
        (id, op),
  ];
  final end = switch (block.end) {
    Branch(:final condition, :final yes, :final no) => switch (negated(
      condition,
    )) {
      final tested? => Branch(tested, no, yes),
      null => block.end,
    },
    final end => end,
  };
  for (final (id, _) in block.definitions) {
    ops.remove(id);
  }
  if (unused.isEmpty) return block;
  return block.changed(
    definitions: [
      for (final d in definitions)
        if (!unused.contains(d.$1)) d,
    ],
    end: end,
  );
}
