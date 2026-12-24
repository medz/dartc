part of '../dartc_lowering.dart';

/// A branch or a choice on a comparison being zero tests the comparison
/// itself with its arms swapped, so a target can use the flags the comparison
/// sets instead of materializing it first. `a <= b` arrives as `!(b < a)`.
List<BasicBlock<WordOp>> _testsOfComparisons(
  Iterable<BasicBlock<WordOp>> blocks,
) {
  final uses = <ValueId, int>{};
  void use(ValueId value) => uses[value] = (uses[value] ?? 0) + 1;
  for (final block in blocks) {
    for (final (_, op) in block.definitions) {
      op.inputs.forEach(use);
    }
    block.end.inputs.forEach(use);
  }
  return [for (final block in blocks) _swapped(block, uses)];
}

BasicBlock<WordOp> _swapped(BasicBlock<WordOp> block, Map<ValueId, int> uses) {
  final ops = {for (final (id, op) in block.definitions) id: op};
  final unused = <ValueId>{};

  /// The comparison that the only use of [condition] tests for being zero.
  ValueId? negated(ValueId condition) {
    if (uses[condition] != 1) return null;
    if (ops[condition] case EqualI64(:final left, :final right)) {
      final (tested, zero) = switch ((ops[left], ops[right])) {
        (_, ConstI64(bits: 0)) => (left, right),
        (ConstI64(bits: 0), _) => (right, left),
        _ => (null, null),
      };
      if (tested != null && ops[tested] is Comparison) {
        unused.add(condition);
        if (uses[zero] == 1) unused.add(zero!);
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
  if (unused.isEmpty) return block;
  return block.changed(
    definitions: [
      for (final d in definitions)
        if (!unused.contains(d.$1)) d,
    ],
    end: end,
  );
}
