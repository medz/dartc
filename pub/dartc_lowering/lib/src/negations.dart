part of '../dartc_lowering.dart';

/// A branch or a choice on a comparison being zero tests the comparison
/// itself with its arms swapped, so a target can use the flags the comparison
/// sets instead of materializing it first. `a <= b` arrives as `!(b < a)`.
List<BasicBlock<WordOp>> _testsOfComparisons(
  List<BasicBlock<WordOp>> blocks,
  int limit,
) {
  // Tests set the lowest bit. Each other use adds two.
  final uses = Int32List(limit);
  final ops = ValueTable<WordOp>(limit), tested = ValueTable<ValueId>(limit);
  void use(Iterable<ValueId> inputs, ValueId? condition) {
    for (final v in inputs) {
      uses[v.index] += 2;
    }
    if (condition case ValueId(:final index)) uses[index] = uses[index] - 2 | 1;
  }

  for (final block in blocks) {
    for (final (id, op) in block.definitions) {
      ops[id] = op;
      use(op.inputs, op is SelectI64 ? op.condition : null);
    }
    final end = block.end;
    use(end.inputs, end is Branch ? end.condition : null);
  }
  var any = false;
  for (final block in blocks) {
    for (final (id, op) in block.definitions) {
      if (op is! EqualI64 || uses[id.index] != 1) continue;
      final (value, zero) = ops[op.left] is Comparison
          ? (op.left, op.right)
          : (op.right, op.left);
      if (ops[value] is! Comparison) continue;
      if (ops[zero] case ConstI64(bits: 0)) {
        tested[id] = value;
        uses[zero.index] -= 2;
        any = true;
      }
    }
  }
  if (!any) return blocks;
  return [
    for (final block in blocks)
      block.changed(
        definitions: [
          for (final (id, op) in block.definitions)
            if (tested[id] == null && (op is! ConstI64 || uses[id.index] != 0))
              (
                id,
                switch (op) {
                  SelectI64() => switch (tested[op.condition]) {
                    final value? => SelectI64(value, op.ifFalse, op.ifTrue),
                    null => op,
                  },
                  _ => op,
                },
              ),
        ],
        end: switch (block.end) {
          Branch(:final condition, :final yes, :final no)
              when tested[condition] != null =>
            Branch(tested[condition]!, no, yes),
          final end => end,
        },
      ),
  ];
}
