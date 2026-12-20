part of '../dartc_lowering.dart';

/// A nonnegative literal, or a loop parameter that still satisfies its
/// last test. Check all initial values and every update, including the
/// one that first exceeds the upper bound.
final class _LoopBounds(final MirFunction body) {
  late final _blocks = body.indexBlocks();
  late final _defs = {
    for (final b in body.blocks)
      for (final (id, op) in b.definitions) id: (b.id, op),
  };
  late final _owners = {
    for (final b in body.blocks)
      for (final p in b.parameters) p: b,
  };

  int? literal(ValueId id) => switch (_defs[id]?.$2) {
    IntLiteral(:final value) when value >= 0 => value,
    _ => null,
  };

  int? bound(ValueId id, BlockId use) {
    final direct = literal(id);
    if (direct != null) return direct;
    final head = _owners[id];
    if (head == null || head.id == body.blocks.first.id) return null;
    final end = head.end;
    if (end is! Branch) return null;
    var test = _defs[end.condition]?.$2;
    var inverted = false;
    if (test case WordEquals(:final left, :final right)
        when literal(right) == 0) {
      test = _defs[left]?.$2;
      inverted = true;
    }
    if (test is! IntLess) return null;
    final inclusive = test.right == id;
    if (!inclusive && test.left != id) return null;
    final limit = literal(inclusive ? test.left : test.right);
    if (limit == null || !inclusive && limit == 0) return null;
    final maximum = inclusive ? limit : limit - 1;
    // After taking the failing edge, a use must first pass the test
    // again. Also exclude any path that bypasses this header.
    final other = inclusive != inverted ? end.yes : end.no;
    final excluded = <BlockId>{head.id};
    final pending = [body.blocks.first.id, other.block];
    while (pending.isNotEmpty) {
      final k = pending.removeLast();
      if (!excluded.add(k)) continue;
      for (final edge in _blocks[k]!.end.edges) {
        pending.add(edge.block);
      }
    }
    if (excluded.contains(use)) return null;
    final index = head.parameters.indexOf(id);
    for (final block in body.blocks) {
      for (final edge in block.end.edges) {
        if (edge.block != head.id) continue;
        final v = edge.arguments[index];
        if (literal(v) != null || v == id) continue;
        if (_defs[v] case (final where, IntAdd(:final left, :final right))
            when left == id && !excluded.contains(where)) {
          final add = literal(right);
          if (add != null && add <= 0x7fffffffffffffff - maximum) continue;
        }
        return null;
      }
    }
    return maximum;
  }
}

extension on _Lowering {
  /// The unsigned magnitude of the least int is representable as a word.
  /// Divide it before restoring the sign, as num.~/ requires.
  WordOp _truncate(ValueId x, ValueId divisor) {
    final zero = _number(0);
    final negative = _add(SignedLessI64(x, zero));
    final magnitude = _add(SelectI64(negative, _add(SubI64(zero, x)), x));
    final result = _add(UnsignedDivideI64(magnitude, divisor));
    return SelectI64(negative, _add(SubI64(zero, result)), result);
  }

  /// For x < 0, x % d = d - 1 - ((~x) % d), including the least int.
  /// A loop's successful test can establish a smaller unsigned dividend.
  WordOp _modulo(ValueId x, ValueId d, BlockId where) {
    final divisor = _bounds.literal(d);
    if (divisor != null && divisor & (divisor - 1) == 0) {
      return AndI64(x, _number(divisor - 1));
    }
    final bound = _bounds.bound(x, where);
    if (bound != null) {
      final quotient = _quotient(x, d, bound, divisor);
      return SubProductI64(x, quotient, d);
    }
    final negative = _add(SignedLessI64(x, _number(0)));
    final magnitude = _add(
      SelectI64(negative, _add(XorI64(x, _number(-1))), x),
    );
    final quotient = _add(UnsignedDivideI64(magnitude, d));
    final remainder = _add(SubProductI64(magnitude, quotient, d));
    final other = _add(SubI64(_add(SubI64(d, _number(1))), remainder));
    return SelectI64(negative, other, remainder);
  }

  /// If x*d < 2^s, rounding 2^s/d up adds less than 1/d to x/d.
  /// This cannot cross the next integer. Prove the product fits as well.
  ValueId _quotient(ValueId x, ValueId d, int limit, int? divisor) {
    if (divisor != null && limit < divisor) return _number(0);
    if (divisor != null && limit.bitLength + divisor.bitLength < 63) {
      final scale = 1 << (limit * divisor).bitLength;
      final factor = (scale - 1) ~/ divisor + 1;
      if (limit <= 0x7fffffffffffffff ~/ factor) {
        final product = _add(MulI64(x, _number(factor)));
        return _add(UnsignedDivideI64(product, _number(scale)));
      }
    }
    return _add(UnsignedDivideI64(x, d));
  }
}
