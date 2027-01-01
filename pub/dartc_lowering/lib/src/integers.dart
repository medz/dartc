part of '../dartc_lowering.dart';

/// A nonnegative literal, or a loop parameter that still satisfies its
/// last test. Check all initial values and every update, including the
/// one that first exceeds the upper bound.
final class _LoopBounds(final MirFunction body) {
  late final dominators = body.dominators;
  late final _blocks = body.blockTable;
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

  /// The blocks entered only after a test has shown a value nonnegative, each
  /// with the greatest number that it can be, if the test tells.
  late final _nonnegative = () {
    final facts = <ValueId, List<_Nonnegative>>{};
    void hold(ValueId value, Edge edge, [int? limit]) {
      if (body.incoming.count(edge.block) == 1) {
        (facts[value] ??= []).add(_Nonnegative(edge.block, limit));
      }
    }

    int? number(ValueId id) => switch (_defs[id]?.$2) {
      IntLiteral(:final value) => value,
      _ => null,
    };
    for (final b in body.blocks) {
      if (b.end case final Branch end) {
        final (test, yes, no) = _test(end);
        switch (test) {
          case IntBelow(:final left, :final right):
            final limit = number(right);
            hold(left, yes, limit == null ? null : limit - 1);
          case IntLess(:final left, :final right):
            // At least -1 is less than the value, or it is no less than zero.
            if (number(left) case final n? when n >= -1) hold(right, yes);
            if (number(right) case final n? when n >= 0) hold(left, no);
          default:
            break;
        }
      }
    }
    return facts;
  }();

  /// What decides [end], and where it leads if that holds and if not.
  (MirOp?, Edge, Edge) _test(Branch end) {
    final test = _defs[end.condition]?.$2;
    return switch (test) {
      WordEquals(:final left, :final right) when literal(right) == 0 => (
        _defs[left]?.$2,
        end.no,
        end.yes,
      ),
      _ => (test, end.yes, end.no),
    };
  }

  Iterable<_Nonnegative> _shown(ValueId id, BlockId use) =>
      (_nonnegative[id] ?? const []).where(
        (fact) => dominators.dominates(fact.from, use),
      );

  bool nonnegative(ValueId id, BlockId use) =>
      literal(id) != null || _shown(id, use).isNotEmpty;

  int? bound(ValueId id, BlockId use) {
    final direct = literal(id);
    if (direct != null) return direct;
    for (final _Nonnegative(:limit) in _shown(id, use)) {
      if (limit != null) return limit;
    }
    final head = _owners[id];
    if (head == null || head.id == body.blocks.first.id) return null;
    final end = head.end;
    if (end is! Branch) return null;
    final (test, yes, no) = _test(end);
    if (test is! IntLess) return null;
    final inclusive = test.right == id;
    if (!inclusive && test.left != id) return null;
    final limit = literal(inclusive ? test.left : test.right);
    if (limit == null || !inclusive && limit == 0) return null;
    final maximum = inclusive ? limit : limit - 1;
    // After taking the failing edge, a use must first pass the test
    // again. Also exclude any path that bypasses this header.
    final other = inclusive ? yes : no;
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
  WordOp _scalar(ScalarOp op) => switch (op) {
    IntLiteral(:final value) => ConstI64(value),
    NullLiteral() || Uncaught() => ConstI64(0),
    IntToDouble(:final value) => SignedI64ToF64(value),
    DoubleToInt(:final direction, :final value) => F64ToSignedI64(
      direction,
      value,
    ),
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
    SwapBytes(:final bytes, :final value) => SwapBytesI64(
      value,
      AccessWidth.values.firstWhere((w) => w.bytes == bytes),
    ),
    DoubleSqrt(:final value) => SqrtF64(value),
    DoubleProduct(:final mode, :final left, :final right, :final term) =>
      ProductF64(mode, left, right, term),
    IsNull(:final value) => EqualI64(value, _number(0)),
    LanesOp() => _lanes(op),
    BinaryWord(:final left, :final right) => _binary(op, left, right),
  };

  /// [more] than [value], if that is in an object or itself such a sum that
  /// nothing else needs.
  WordOp? _sumOfNumbers(ValueId value, int? more) {
    if (more == null ||
        _sources[value] is! PayloadOf && function.usesOf(value) != 1) {
      return null;
    }
    final (base, start) = _apart(value);
    final at = start + more;
    return base == value
        ? null
        : at == 0
        ? CopyI64(base)
        : _offsetOf(base, at);
  }

  /// [more] than [value], if that is near an address that an access has made.
  WordOp? _nearFar(ValueId value, int? more) {
    if (more == null || _far.isEmpty) return null;
    final (base, start) = _apart(value);
    if (_far[base] case (final known, final far)?
        when _isNear(start + more - far, 1)) {
      return _offsetOf(known, start + more - far);
    }
    return null;
  }

  /// The object that starts at [address], or [address] if none does.
  ValueId _plain(ValueId address) => switch (_apart(address)) {
    (final object, 0) => object,
    _ => address,
  };

  /// [base] and [sign] times [term], if nothing else needs that term, which is
  /// a value times what the index of an address can be scaled by.
  WordOp? _multipleMore(ValueId base, ValueId term, int sign) {
    if (function.usesOf(term) != 1) return null;
    final (of, factor) = _scaled(term, 1);
    return factor == 1 || factor > 8
        ? null
        : SubProductI64(base, of, _number(-sign * factor));
  }

  WordOp _binary(BinaryWord op, ValueId left, ValueId right) => switch (op) {
    IntAdd() =>
      _nearFar(left, _knownNumber(right)) ??
          _sumOfNumbers(left, _knownNumber(right)) ??
          _multipleMore(left, right, 1) ??
          _multipleMore(right, left, 1) ??
          AddI64(_plain(left), _plain(right)),
    IntSubtract() =>
      _sumOfNumbers(left, switch (_knownNumber(right)) {
            final n? => -n,
            null => null,
          }) ??
          _multipleMore(left, right, -1) ??
          SubI64(left, right),
    // A comparison is one or zero, so its product chooses.
    IntMultiply() => switch ((_sources[left], _sources[right])) {
      (IntLess() || WordEquals(), _) => SelectI64(left, right, _number(0)),
      (_, IntLess() || WordEquals()) => SelectI64(right, left, _number(0)),
      // Targets read a constant factor from the right.
      (IntLiteral(), _) => MulI64(right, left),
      _ => MulI64(left, right),
    },
    IntAnd() => _lowBits(left, right) ?? AndI64(left, right),
    IntOr() => _turned(left, right) ?? OrI64(left, right),
    IntXor() => _turned(left, right) ?? XorI64(left, right),
    IntMultiplyHigh(:final signed) => MultiplyHighI64(
      left,
      right,
      signed: signed,
    ),
    IntModulo() => _modulo(op, _sourceBlock),
    IntQuotient(:final natural) => _truncate(
      left,
      right,
      _sourceBlock,
      natural: natural,
    ),
    IntShiftLeft() => switch (_bitCount(right)) {
      final count? => ShiftLeftI64(left, count),
      null => SelectI64(
        _add(SignedLessI64(right, _number(64))),
        _add(ShiftLeftI64(left, right)),
        _number(0),
      ),
    },
    IntShiftRight(:final signed) => _shiftRight(left, right, signed: signed),
    IntRotateRight32() => RotateRightI32(left, _knownNumber(right)!),
    WordEquals() => EqualI64(left, right),
    DoubleArithmetic(:final operation) => BinaryF64(operation, left, right),
    DoubleLess(:final orEqual) => LessF64(left, right, orEqual: orEqual),
    DoubleEquals() => _equalDoubles(left, right),
    IntDoubleEquals() => _equalIntDouble(left, right),
    IntLess() => SignedLessI64(left, right),
    IntBelow() || IntCarry() => UnsignedLessI64(left, right),
    JoinedHalves() => _ofHalves(left, right),
    LanesArithmetic(:final operation, :final width) => BinaryLanes(
      operation,
      width,
      left,
      right,
    ),
  };

  /// The word that two shifts turn, if these are of the same and leave no bit
  /// to both.
  WordOp? _turned(ValueId left, ValueId right) {
    var (up, down) = (_sources[left], _sources[right]);
    if (up is! IntShiftLeft) (up, down) = (down, up);
    if (up is! IntShiftLeft || down is! IntShiftRight) return null;
    final by = _bounds.literal(down.right), rest = _bounds.literal(up.right);
    if (by == null || rest == null || by < 1 || rest < 1) return null;
    return up.left == down.left && !down.signed && by + rest == 64
        ? RotateRightI64(up.left, by)
        : null;
  }

  /// A read of only those bytes of a field that the [mask] keeps, if the field
  /// is as it was when [value] was read.
  WordOp? _lowBits(ValueId value, ValueId mask) {
    final width = switch (_bounds.literal(mask)) {
      0xff => AccessWidth.byte,
      0xffff => AccessWidth.half,
      0xffffffff => AccessWidth.word32,
      _ => null,
    };
    if (width == null || _sources[value] is! ReadField) return null;
    for (final (id, op) in _definitions.reversed) {
      if (id == value) {
        return switch (op) {
          LoadWord(:final address, width: .word, :final offset) => LoadWord(
            address,
            width,
            offset,
          ),
          _ => null,
        };
      }
      if (op.effects.writes.isNotEmpty || op.effects.collects) return null;
    }
    return null;
  }

  /// What to shift by if [count] is below the number of bits in a word, or
  /// else null. A shift reads only the bits that a mask of all of them keeps.
  ValueId? _bitCount(ValueId count) => switch (_sources[count]) {
    IntLiteral(:final value) when value < 64 => count,
    IntAnd(:final left, :final right) => switch (_bounds.literal(right)) {
      63 => left,
      final n? when n >= 0 && n < 64 => count,
      _ => null,
    },
    IntLess() || IntBelow() || WordEquals() || IsNull() => count,
    _ => null,
  };

  WordOp _shiftRight(ValueId value, ValueId count, {required bool signed}) {
    if (_bounds.literal(count) case final n?) {
      if (n == 0) return CopyI64(value);
      if (n < 64) return ShiftRightI64(value, n, signed: signed);
      return signed ? ShiftRightI64(value, 63, signed: true) : ConstI64(0);
    }
    if (_bitCount(count) case final bits?) {
      return ShiftRightByI64(value, bits, signed: signed);
    }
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
  WordOp _truncate(
    ValueId x,
    ValueId divisor,
    BlockId where, {
    required bool natural,
  }) {
    if (_bounds.bound(x, where) case final bound?) {
      return CopyI64(_quotient(x, divisor, bound, _bounds.literal(divisor)));
    }
    if (natural || _bounds.nonnegative(x, where)) {
      return _ratio(x, divisor, where, signed: false);
    }
    if (_bounds.literal(divisor) case final n? when n & (n - 1) == 0) {
      final bits = n.bitLength - 1;
      if (bits == 0) return CopyI64(x);
      // One less than the divisor turns rounding down into rounding up.
      final sign = bits == 1 ? x : _add(ShiftRightI64(x, 63, signed: true));
      final less = _add(ShiftRightI64(sign, 64 - bits));
      return ShiftRightI64(_add(AddI64(x, less)), bits, signed: true);
    }
    if (_bounds.nonnegative(divisor, where)) {
      return _ratio(x, divisor, where, signed: true);
    }
    final zero = _number(0);
    final negative = _add(SignedLessI64(x, zero));
    final magnitude = _add(SelectI64(negative, _add(SubI64(zero, x)), x));
    final result = _add(UnsignedDivideI64(magnitude, divisor));
    return SelectI64(negative, _add(SubI64(zero, result)), result);
  }

  /// The quotient of [x], which is at least zero or [signed], and a divisor
  /// above zero. In a loop a product takes the place of a division by a number:
  /// with `2^s < d < 2^(s + 1)` the factor is above `2^(64 + s) / d` by at most
  /// 1. That adds less than `1 / d` to the quotient of a number up to 2^63,
  /// which cannot cross the next integer. Elsewhere the division takes less
  /// room.
  WordOp _ratio(ValueId x, ValueId d, BlockId where, {required bool signed}) {
    final divisor = _bounds.literal(d);
    if (divisor == null ||
        divisor & (divisor - 1) == 0 ||
        _bounds.dominators.around(where).isEmpty) {
      return signed ? SignedDivideI64(x, d) : UnsignedDivideI64(x, d);
    }
    final shift = divisor.bitLength - 1;
    final ratio = (BigInt.one << 64 + shift) ~/ BigInt.from(divisor);
    final factor = _number(ratio.toSigned(64).toInt() + 1);
    final product = _add(MultiplyHighI64(x, factor));
    if (!signed) return ShiftRightI64(product, shift);
    // The product is without signs, so an x below zero counts as 2^64 more. The
    // shift rounds down, which gives such a one 1 less than rounding to zero.
    final sign = _add(ShiftRightI64(x, 63, signed: true));
    final whole = _add(SubI64(product, _add(AndI64(sign, factor))));
    return SubI64(_add(ShiftRightI64(whole, shift, signed: true)), sign);
  }

  /// The remainder of a division that rounds toward zero is below zero only by
  /// less than the divisor, and zero just where this one is. A divisor above
  /// the largest int only looks negative, which no remainder depends on.
  /// A loop's successful test can establish a smaller unsigned dividend.
  WordOp _modulo(IntModulo op, BlockId where) {
    final IntModulo(left: x, right: d) = op;
    final divisor = _bounds.literal(d);
    if (divisor != null && divisor & (divisor - 1) == 0) {
      return AndI64(x, _number(divisor - 1));
    }
    final bound = _bounds.bound(x, where);
    if (bound != null) {
      final quotient = _quotient(x, d, bound, divisor);
      return SubProductI64(x, quotient, d);
    }
    if (op.natural || _bounds.nonnegative(x, where)) {
      return SubProductI64(x, _add(_ratio(x, d, where, signed: false)), d);
    }
    final quotient = _add(_ratio(x, d, where, signed: true));
    final remainder = SubProductI64(x, quotient, d);
    if (_zeroTested.contains(op)) return remainder;
    final least = _add(remainder);
    return SelectI64(
      _add(SignedLessI64(least, _number(0))),
      _add(AddI64(least, d)),
      least,
    );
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

  /// The remainders that the function only compares with zero.
  Set<MirOp> _findZeroTested() {
    final read = <ValueId>{};
    for (final b in function.blocks) {
      for (final (_, op) in b.definitions) {
        if (op case WordEquals(:final right) when _knownNumber(right) == 0) {
          read.add(right);
        } else {
          read.addAll(op.inputs);
        }
      }
      if (b.end is Return) read.addAll(b.end.inputs);
      for (final e in b.end.edges) {
        read.addAll(e.arguments);
      }
    }
    return {
      for (final b in function.blocks)
        for (final (id, op) in b.definitions)
          if (op is IntModulo && !read.contains(id)) op,
    };
  }
}

/// From which block on a value is nonnegative, and the most that it can be.
final class _Nonnegative(final BlockId from, final int? limit);
