part of '../dartc_lowering.dart';

/// A branch on a comparison being zero tests the comparison itself with
/// its edges swapped, so a target can branch on the flags the comparison
/// sets instead of materializing it first. `a <= b` arrives as `!(b < a)`.
List<BasicBlock<WordOp>> _branchesOnComparisons(
  Iterable<BasicBlock<WordOp>> blocks,
) {
  final uses = <ValueId, int>{};
  void use(ValueId value) => uses[value] = (uses[value] ?? 0) + 1;
  for (final block in blocks) {
    for (final (_, op) in block.definitions) {
      operandsOf(op).forEach(use);
    }
    block.end.inputs.forEach(use);
  }
  return [for (final block in blocks) _swapped(block, uses) ?? block];
}

BasicBlock<WordOp>? _swapped(BasicBlock<WordOp> block, Map<ValueId, int> uses) {
  if (block.end case Branch(:final condition, :final yes, :final no)
      when uses[condition] == 1) {
    final ops = {for (final (id, op) in block.definitions) id: op};
    if (ops[condition] case EqualI64(:final left, :final right)) {
      final (tested, zero) = switch ((ops[left], ops[right])) {
        (_, ConstI64(bits: 0)) => (left, right),
        (ConstI64(bits: 0), _) => (right, left),
        _ => (null, null),
      };
      if (tested != null && ops[tested] is CompareI64) {
        return BasicBlock(
          block.id,
          block.parameters,
          [
            for (final (id, op) in block.definitions)
              if (id != condition && (id != zero || uses[zero] != 1)) (id, op),
          ],
          Branch(tested, no, yes),
          cold: block.cold,
        );
      }
    }
  }
  return null;
}
