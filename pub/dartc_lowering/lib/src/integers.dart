part of '../dartc_lowering.dart';

/// A nonnegative literal, or a loop parameter that still satisfies its
/// last test. Check all initial values and every update, including the
/// one that first exceeds the upper bound.
final class _LoopBounds(final MirFunction body) {
  late final dominators = Dominators(body.blocks);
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

  /// The blocks entered only after a test has shown a value nonnegative.
  late final _nonnegative = () {
    final incoming = <BlockId, int>{};
    for (final b in body.blocks) {
      for (final edge in b.end.edges) {
        incoming[edge.block] = (incoming[edge.block] ?? 0) + 1;
      }
    }
    final facts = <ValueId, List<BlockId>>{};
    for (final b in body.blocks) {
      if (b.end case Branch(:final condition, :final yes, :final no)) {
        if (_defs[condition]?.$2 case IntLess(:final left, :final right)) {
          // At least -1 is less than the value, or it is no less than zero.
          for (final (value, limit, least, edge) in [
            (right, left, -1, yes),
            (left, right, 0, no),
          ]) {
            if (_defs[limit]?.$2 case IntLiteral(value: final n)
                when n >= least && incoming[edge.block] == 1) {
              (facts[value] ??= []).add(edge.block);
            }
          }
        }
      }
    }
    return facts;
  }();

  bool nonnegative(ValueId id, BlockId use) =>
      _nonnegative[id]?.any((b) => dominators.dominates(b, use)) ?? false;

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

  /// Enclose the integer expression in [-limit,limit] or [0,limit].
  /// Follow only definitions with a nonnegative literal operand. Each
  /// step visits a strict dominator. Check the intermediate operations
  /// too, since a wrapped product need not have its inputs' signs.
  ({int limit, bool nonnegative})? exactRange(ValueId value, BlockId where) {
    const exact = 1 << 53;
    final chain = <(BinaryWord, int)>[];
    var upper = bound(value, where);
    while (upper == null) {
      final op = _defs[value]?.$2;
      if (op is! BinaryWord) return null;
      final c = literal(op.right);
      if (c == null) return null;
      if (op is IntAnd || op is IntModulo) {
        upper = op is IntAnd ? c : c - 1;
        break;
      }
      if (op is! IntAdd && op is! IntSubtract && op is! IntMultiply) {
        return null;
      }
      chain.add((op, c));
      value = op.left;
      upper = bound(value, where);
    }
    if (upper > exact) return null;
    var limit = upper;
    var nonnegative = true;
    for (final (op, c) in chain.reversed) {
      if (op is IntMultiply) {
        if (c != 0 && limit > exact ~/ c) return null;
        limit *= c;
      } else {
        if (c > exact - limit) return null;
        limit += c;
        if (op is IntSubtract) nonnegative = false;
      }
    }
    return (limit: limit, nonnegative: nonnegative);
  }
}

extension on _Lowering {
  WordOp _scalar(ScalarOp op) => switch (op) {
    IntLiteral(:final value) => ConstI64(value),
    NullLiteral() || Uncaught() => ConstI64(0),
    IntToDouble(:final value) => SignedI64ToF64(value),
    DoubleToInt(:final value) => F64ToSignedI64(value),
    DoubleRound(:final direction, :final value) => RoundF64(direction, value),
    DoubleToSingle(:final value) => ZeroExtendI32(
      _add(ConvertFloat(value, narrow: true)),
    ),
    SingleToDouble(:final value) => ConvertFloat(value, narrow: false),
    BitCount(:final of, :final value) => switch (of) {
      .leadingZeros => CountZerosI64(value),
      .trailingZeros => CountZerosI64(value, trailing: true),
      .ones => PopulationI64(value),
    },
    DoubleSqrt(:final value) => SqrtF64(value),
    NumericCall() => _numericCall(op),
    IsNull(:final value) => EqualI64(value, _number(0)),
    BinaryWord(:final left, :final right) => _binary(op, left, right),
  };

  WordOp _binary(BinaryWord op, ValueId left, ValueId right) => switch (op) {
    IntAdd() => AddI64(left, right),
    IntSubtract() => SubI64(left, right),
    // A comparison is one or zero, so its product chooses.
    IntMultiply() => switch ((_sources[left], _sources[right])) {
      (IntLess() || WordEquals(), _) => SelectI64(left, right, _number(0)),
      (_, IntLess() || WordEquals()) => SelectI64(right, left, _number(0)),
      // Targets read a constant factor from the right.
      (IntLiteral(), _) => MulI64(right, left),
      _ => MulI64(left, right),
    },
    IntAnd() => AndI64(left, right),
    IntOr() => OrI64(left, right),
    IntXor() => XorI64(left, right),
    IntMultiplyHigh() => MultiplyHighI64(left, right),
    IntModulo() => _modulo(left, right, _sourceBlock),
    IntQuotient() => _truncate(left, right, _sourceBlock),
    IntShiftLeft() =>
      _countsBits(right)
          ? ShiftLeftI64(left, right)
          : SelectI64(
              _add(SignedLessI64(right, _number(64))),
              _add(ShiftLeftI64(left, right)),
              _number(0),
            ),
    IntShiftRight(:final signed) => _shiftRight(left, right, signed: signed),
    WordEquals() => EqualI64(left, right),
    DoubleArithmetic(:final operation) => BinaryF64(operation, left, right),
    DoubleLess(:final orEqual) => LessF64(left, right, orEqual: orEqual),
    DoubleEquals() => _equalDoubles(left, right),
    IntDoubleEquals() => _equalIntDouble(left, right),
    IntLess() => SignedLessI64(left, right),
    IntBelow() => UnsignedLessI64(left, right),
  };

  /// Whether a count is below the number of bits in a word.
  bool _countsBits(ValueId count) => switch (_sources[count]) {
    IntLiteral(:final value) => value < 64,
    IntAnd(:final right) => (_bounds.literal(right) ?? 64) < 64,
    _ => false,
  };

  WordOp _shiftRight(ValueId value, ValueId count, {required bool signed}) {
    if (_bounds.literal(count) case final n?) {
      if (n == 0) return CopyI64(value);
      if (n < 64) return ShiftRightI64(value, n, signed: signed);
      return signed ? ShiftRightI64(value, 63, signed: true) : ConstI64(0);
    }
    if (_countsBits(count))
      return ShiftRightByI64(value, count, signed: signed);
    final inside = _add(SignedLessI64(count, _number(64)));
    if (signed) {
      final least = _add(SelectI64(inside, count, _number(63)));
      return ShiftRightByI64(value, least, signed: true);
    }
    final shifted = _add(ShiftRightByI64(value, count, signed: false));
    return SelectI64(inside, shifted, _number(0));
  }

  /// The unsigned magnitude of the least int is representable as a word.
  /// Divide it before restoring the sign, as num.~/ requires.
  WordOp _truncate(ValueId x, ValueId divisor, BlockId where) {
    if (_bounds.nonnegative(x, where)) return UnsignedDivideI64(x, divisor);
    if (_bounds.literal(divisor) case final n? when n & (n - 1) == 0) {
      final bits = n.bitLength - 1;
      if (bits == 0) return CopyI64(x);
      // One less than the divisor turns rounding down into rounding up.
      final sign = bits == 1 ? x : _add(ShiftRightI64(x, 63, signed: true));
      final less = _add(ShiftRightI64(sign, 64 - bits));
      return ShiftRightI64(_add(AddI64(x, less)), bits, signed: true);
    }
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
    if (_bounds.nonnegative(x, where)) {
      return SubProductI64(x, _add(UnsignedDivideI64(x, d)), d);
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

  WordOp _numericCall(NumericCall call) {
    final fn = call.function;
    if (fn == .remainder || fn == .modulo) {
      final [x, y] = call.arguments;
      if ((_sources[x], _sources[y]) case (
        IntToDouble(:final value),
        IntLiteral(value: final divisor),
      )) {
        final reduced = _scaledResidue(value, divisor, fn == .modulo);
        if (reduced != null) return reduced;
      }
    }
    return CallDirect(fn.declaration, call.arguments, signature: fn.signature);
  }

  // x / (d/2^s) and (x*2^s) / d have the same truncating quotient.
  // Work with nonnegative magnitudes, then restore the sign, even for
  // a zero remainder. Modulo instead returns a nonnegative residue.
  WordOp? _scaledResidue(ValueId x, int bits, bool modulo) {
    final scale = _dyadic(bits);
    if (scale == null) return null;
    final (d, shift) = scale;
    if (shift >= 63) return null;
    final range = _bounds.exactRange(x, _sourceBlock);
    if (range == null || range.limit > 0x7fffffffffffffff >>> shift) {
      return null;
    }
    final limit = range.limit << shift;
    final zero = _number(0);
    final negative = range.nonnegative ? null : _add(SignedLessI64(x, zero));
    final magnitude = negative == null
        ? x
        : _add(SelectI64(negative, _add(SubI64(zero, x)), x));
    final scaled = shift == 0
        ? magnitude
        : _add(ShiftLeftI64(magnitude, _number(shift)));
    final divisor = _number(d);
    final quotient = _quotient(scaled, divisor, limit, d);
    var residue = _add(SubProductI64(scaled, quotient, divisor));
    if (modulo && negative != null) {
      final complement = _add(SubI64(divisor, residue));
      final nonzero = _add(SelectI64(residue, complement, zero));
      residue = _add(SelectI64(negative, nonzero, residue));
    }
    WordOp result = SignedI64ToF64(residue);
    if (shift != 0) {
      result = BinaryF64(
        .multiply,
        _add(result),
        _number((1023 - shift) << 52),
      );
    }
    if (!modulo && negative != null) {
      return OrI64(_add(result), _add(AndI64(x, _number(1 << 63))));
    }
    return result;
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

/// Write a finite nonzero binary64 divisor as d / 2^s. Both the
/// numerator and every unsigned residue fit in 53 bits. Larger scales
/// and subnormal divisors remain on the general floating-point path.
(int, int)? _dyadic(int bits) {
  final exponent = (bits >>> 52) & 2047;
  if (exponent == 0 || exponent > 1075) return null;
  final m = (1 << 52) | (bits & ((1 << 52) - 1));
  final shift = 1075 - exponent;
  final zeros = (m & -m).bitLength - 1;
  final drop = zeros < shift ? zeros : shift;
  return (m >>> drop, shift - drop);
}
