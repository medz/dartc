part of 'allocation.dart';

bool usesProducts(LirFunction function) {
  for (final block in function.blocks) {
    for (final (_, op) in block.definitions) {
      if (op is ProductF64) return true;
    }
  }
  return false;
}

/// A baseline without fused operations uses two roundings for an
/// accumulation. The residual of a product needs the split operands.
/// Expand before allocation, so that all temporary intervals, including
/// any spilled values, take part in the ordinary frame calculation.
LirFunction separateProducts(LirFunction function) {
  if (!usesProducts(function)) return function;
  var next = function.valueLimit;
  BasicBlock<WordOp> expand(BasicBlock<WordOp> block) {
    final ops = <(ValueId, WordOp)>[];
    ValueId emit(WordOp op) {
      final id = ValueId(next++);
      ops.add((id, op));
      return id;
    }

    ValueId mul(ValueId a, ValueId b) => emit(BinaryF64(.multiply, a, b));
    ValueId sub(ValueId a, ValueId b) => emit(BinaryF64(.subtract, a, b));
    ValueId sum(ValueId a, ValueId b) => emit(BinaryF64(.add, a, b));
    // Round each factor to 26 bits, giving exact products of the high
    // halves. The low parts are differences of nearby values.
    (ValueId, ValueId) split(ValueId x) {
      final rounded = emit(AddI64(x, emit(ConstI64(1 << 26))));
      final bits = emit(AndI64(rounded, emit(ConstI64(-(1 << 27)))));
      // The mask uses a word register. Copy the resulting double
      // once for the subtraction and both high-part products.
      final high = emit(CopyI64(bits));
      return (high, sub(x, high));
    }

    WordOp product(ProductF64 op) {
      final x = op.left, y = op.right;
      if (op.mode == .accumulate) return BinaryF64(.add, op.term, mul(x, y));
      final rounded = op.mode == .correction ? mul(x, y) : op.term;
      final head = op.mode == .correction ? sub(op.term, rounded) : null;
      final (a, u) = split(x);
      final (b, v) = x == y ? (a, u) : split(y);
      final d = sub(mul(a, b), rounded);
      // Consume the high halves first. All partial products are
      // finite, so swapping factors here also preserves signed zeros.
      final cross = mul(b, u);
      final e = sum(sum(d, cross), x == y ? cross : mul(a, v));
      final error = BinaryF64(.add, mul(u, v), e);
      return head == null ? error : BinaryF64(.subtract, head, emit(error));
    }

    for (final (id, op) in block.definitions) {
      final value = op is ProductF64 ? product(op) : op;
      ops.add((id, value));
    }
    return BasicBlock(
      block.id,
      block.parameters,
      ops,
      block.end,
      cold: block.cold,
    );
  }

  return function.withBlocks(function.blocks.map(expand));
}
