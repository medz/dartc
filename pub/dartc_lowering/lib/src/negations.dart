part of '../dartc_lowering.dart';

/// A branch or a choice on a comparison being zero tests the comparison
/// itself with its arms swapped, so a target can use the flags the comparison
/// sets instead of materializing it first. `a <= b` arrives as `!(b < a)`.
List<BasicBlock<WordOp>> _testsOfComparisons(
  List<BasicBlock<WordOp>> blocks,
  int limit,
) {
  final uses = Int32List(limit), tests = Int32List(limit);
  final ops = ValueTable<WordOp>(limit);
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
  return [for (final block in blocks) _swapped(block, uses, tests, ops)];
}

/// While this lasts, [ops] has only the operations of [block], and [tests] how
/// many of its choices and branches test each value.
BasicBlock<WordOp> _swapped(
  BasicBlock<WordOp> block,
  Int32List uses,
  Int32List tests,
  ValueTable<WordOp> ops,
) {
  void count(int change) {
    for (final (_, op) in block.definitions) {
      if (op is SelectI64) tests[op.condition.index] += change;
    }
    if (block.end case Branch(:final condition)) {
      tests[condition.index] += change;
    }
  }

  count(1);
  for (final (id, op) in block.definitions) {
    ops[id] = op;
  }
  final unused = <ValueId>{};

  /// The comparison that [condition] tests for being zero, if nothing else
  /// than tests here reads that.
  ValueId? negated(ValueId condition) {
    if (ops[condition] case EqualI64(:final left, :final right)) {
      final (tested, zero) = switch ((ops[left], ops[right])) {
        (_, ConstI64(bits: 0)) => (left, right),
        (ConstI64(bits: 0), _) => (right, left),
        _ => (null, null),
      };
      if (tested != null &&
          ops[tested] is Comparison &&
          uses[condition.index] == tests[condition.index]) {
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
  count(-1);
  if (unused.isEmpty) return block;
  return block.changed(
    definitions: [
      for (final d in definitions)
        if (!unused.contains(d.$1)) d,
    ],
    end: end,
  );
}
