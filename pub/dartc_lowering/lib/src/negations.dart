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
  // The latest first, for the value that a test then takes may be one too.
  for (final block in blocks.reversed) {
    for (final (id, op) in block.definitions.reversed) {
      if (op is! EqualI64 || uses[id.index] != 1) continue;
      final (value, zero) = _tested(ops[op.left])
          ? (op.left, op.right)
          : (op.right, op.left);
      if (!_tested(ops[value])) continue;
      if (ops[zero] case ConstI64(bits: 0)) {
        tested[id] = value;
        uses[zero.index] -= 2;
        uses[value.index] = uses[value.index] - 2 | 1;
        any = true;
      }
    }
  }
  if (!any) return blocks;
  // What to test for [condition], and whether to swap the arms.
  (ValueId, bool) test(ValueId condition) {
    var value = condition, swaps = false;
    for (var v = tested[value]; v != null; v = tested[v]) {
      (value, swaps) = (v, !swaps);
    }
    return (value, swaps);
  }

  WordOp choice(SelectI64 op) => switch (test(op.condition)) {
    (final value, true) => SelectI64(value, op.ifFalse, op.ifTrue),
    (final value, _) => SelectI64(value, op.ifTrue, op.ifFalse),
  };

  return [
    for (final block in blocks)
      block.changed(
        definitions: [
          for (final (id, op) in block.definitions)
            if (tested[id] == null && (op is! ConstI64 || uses[id.index] != 0))
              (id, op is SelectI64 ? choice(op) : op),
        ],
        end: switch (block.end) {
          Branch(:final condition, :final yes, :final no) => switch (test(
            condition,
          )) {
            (final value, true) => Branch(value, no, yes),
            (final value, _) => Branch(value, yes, no),
          },
          final end => end,
        },
      ),
  ];
}

/// Whether a branch can test what [op] gives without first having it in a
/// register.
bool _tested(WordOp? op) =>
    op is Comparison || op is LoadWord && op.width == .byte;
