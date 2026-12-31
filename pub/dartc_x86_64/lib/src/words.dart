part of '../dartc_x86_64.dart';

/// Word operations with a choice of instructions.
extension on _Emitter {
  // POPCNT is optional on the baseline target. Sum pairs, nibbles,
  // then bytes. Multiplication puts the total in the high byte.
  void _population(int d, ValueId value) {
    _into(d, value);
    final shifted = d == _tmp ? _ax : _tmp;
    if (d == _tmp) _copy(_floatTemp, _ax);
    void part(int bits) {
      a
        ..mov(shifted, d)
        ..shiftImmediate(.shr, shifted, bits);
    }

    part(1);
    a
      ..constant(_other, 0x5555555555555555)
      ..binary(.and, shifted, _other)
      ..binary(.sub, d, shifted);
    part(2);
    a
      ..constant(_other, 0x3333333333333333)
      ..binary(.and, shifted, _other)
      ..binary(.and, d, _other)
      ..binary(.add, d, shifted);
    part(4);
    a
      ..binary(.add, d, shifted)
      ..constant(_other, 0x0f0f0f0f0f0f0f0f)
      ..binary(.and, d, _other)
      ..constant(_other, 0x0101010101010101)
      ..imul(d, _other)
      ..shiftImmediate(.shr, d, 56);
    if (d == _tmp) _copy(_ax, _floatTemp);
  }

  /// Whether ZF now tells whether the result is zero.
  bool _shiftRight(int d, ShiftRightI64 op) {
    final ShiftRightI64(:value, :bits, :signed) = op;
    _into(d, value);
    // A word with a high half of zeros is not negative.
    final zeros = _narrow.contains(value);
    final shift = signed && !zeros ? Shift.sar : Shift.shr;
    a.shiftImmediate(shift, d, bits, narrow: zeros && bits < 32);
    return bits != 0;
  }

  void _swapBytes(int d, SwapBytesI64 op) {
    _into(d, op.value);
    a.swapBytes(d, narrow: op.width != .word);
    if (op.width == .half) a.shiftImmediate(.shr, d, 16, narrow: true);
  }

  /// Whether ZF tells whether the result is zero.
  bool _logic(
    int d,
    ValueId left,
    ValueId right,
    Alu kind, {
    required bool narrow,
  }) {
    if (kind == .xor && _immediate(right) == -1) {
      _into(d, left);
      a.complement(d, narrow: narrow);
      return false;
    } else if (_immediate(right) case final n?) {
      if (n == 255 && kind == .and) {
        a.extendByte(d, _read(left, _tmp));
        return false;
      } else {
        _into(d, left);
        // A register operand saves at least three bytes per imm32. Two
        // such uses pay for loading the six-byte scratch constant.
        if (n > 127 && alloc.uses(right) > 2) {
          if (!a._holds(_other, n)) a.constant(_other, n);
          a.binary(kind, d, _other, narrow: narrow);
        } else {
          a.binaryImmediate(kind, d, n, narrow: narrow);
        }
      }
    } else if (alloc.locations[right] == Location.inRegister(d)) {
      _apply(kind, d, left, narrow: narrow);
    } else {
      _into(d, left);
      _apply(kind, d, right, narrow: narrow);
    }
    return true;
  }

  void _shiftLeft(
    int d,
    ValueId id,
    ValueId left,
    ValueId right, {
    required bool narrow,
  }) {
    final bits = alloc.constants[left];
    if (alloc.constants[right] case final count?) {
      final n = count & 63;
      if (bits != null) {
        _constant(d, narrow ? (bits << n).toUnsigned(32) : bits << n);
      } else {
        _into(d, left);
        if (n != 0) a.shiftImmediate(.shl, d, n, narrow: narrow);
      }
      return;
    }
    // A single bit needs no fixed count register. Negating it gives
    // a high mask with the same number of low zeros.
    if (bits == 1 || bits == -1) {
      final index = _read(right, _other);
      final target = index == d ? _tmp : d;
      a.binary(.xor, target, target, narrow: true);
      a.setBit(target, index);
      if (bits == -1) a.neg(target);
      _copy(d, target);
      return;
    }
    _shiftByRegister(.shl, d, id, left, right);
  }

  void _shiftByRegister(
    Shift op,
    int d,
    ValueId id,
    ValueId left,
    ValueId right,
  ) {
    const cx = X64Assembler.rcx;
    final count = alloc.locations[right];
    final save =
        d != cx &&
        count != const Location.inRegister(cx) &&
        !alloc.isFreeAt(cx, id);
    // A dying count can share the result. Read it before writing the
    // destination, unless moving it to RCX would overwrite the input.
    final aliases = count == Location.inRegister(d);
    final early =
        aliases && alloc.locations[left] != const Location.inRegister(cx);
    final result = d == cx || (aliases && !early) ? _tmp : d;
    if (!early) _into(result, left);
    if (save) _copy(_other, cx);
    _into(cx, right);
    if (early) _into(result, left);
    a.shiftByCl(op, result);
    if (save) _copy(cx, _other);
    _copy(d, result);
  }

  Set<BlockId> _innermost(Map<BlockId, Set<BlockId>> loops) => {
    for (final body in loops.values)
      if (body.where(loops.containsKey).length == 1) ...body,
  };

  /// Whether an instruction here may run again soon: in a loop, or in a function
  /// without one, which a loop may call.
  bool get _repeats => _inLoops.isEmpty || _inLoops.contains(_here.id);

  /// The register that has [value] for an instruction that keeps the upper half
  /// of its result register [d], and so waits for what was there last. Where
  /// it [_repeats] that can be the result of the time before, unless [value]
  /// comes to all of [d] first.
  int _whole(ValueId value, int d) {
    if (!_repeats) return _read(value, d);
    _into(d, value);
    return d;
  }

  void _fromInt(int x, int from) {
    if (_repeats) a.sse(.xorps, x, x);
    a.intToFloat(x, from);
  }

  void _onDoubles(int d, WordOp op) {
    switch (op) {
      case SignedI64ToF64(:final value):
        final from = _read(value, _tmp);
        _fromInt(d - _xmm, from);
      case ConvertFloat(:final value, :final narrow):
        final from = _whole(value, d) - _xmm;
        a.sse(narrow ? .cvtsd2ss : .cvtss2sd, d - _xmm, from);
      case SqrtF64(:final value):
        a.sse(.sqrtsd, d - _xmm, _whole(value, d) - _xmm);
      case RoundF64(:final direction, :final value):
        _round(d, direction, value);
      case F64ToSignedI64(:final direction, :final value):
        _toInt(d, direction, _read(value, _floatTemp));
      case BinaryF64():
        _floating(d, op);
      case ProductF64():
        _product(d, op);
      default:
        throw StateError('No operation on doubles: $op');
    }
  }

  void _floating(int d, BinaryF64 op) {
    var BinaryF64(:operation, :left, :right) = op;
    final code = operation.opcode;
    if ((operation == .add || operation == .multiply) &&
        (_doubleAt(left) != null ||
            alloc.locations[right] == Location.inRegister(d))) {
      (left, right) = (right, left);
    }
    if (_doubleAt(right) case final at?) {
      _into(d, left);
      return a.sseAt(code, d - _xmm, at);
    }
    // SSE2 overwrites the first operand. Preserve a dying right
    // operand when its register was assigned to this result.
    var r = _read(right, _floatRight);
    if (r == d && left != right) {
      _copy(_floatRight, r);
      r = _floatRight;
    }
    _into(d, left);
    a.sse(code, d - _xmm, r - _xmm);
  }

  void _multiplyHigh(int d, MultiplyHighI64 op) {
    final MultiplyHighI64(:left, :right) = op;
    final factor = alloc.locations[right] == const Location.inRegister(_ax)
        ? left
        : right;
    _into(_ax, factor == right ? left : right);
    a.multiplyWide(_read(factor, _other), signed: op.signed);
    _copy(d, _dx);
  }

  /// The conversion rounds toward zero and gives the least word for every input
  /// out of range.
  void _toInt(int d, Rounding direction, int value) {
    final done = CodeLabel(), inRange = CodeLabel();
    final whole = _floatRight - _xmm;
    var x = value - _xmm;
    if (direction == .nearest) {
      _addHalf(whole, x, d);
      x = whole;
    }
    a
      ..floatToInt(d, x)
      ..constant(_other, 1 << 63)
      ..binary(.cmp, d, _other)
      ..jumpIf(.notEqual, inRange)
      ..floatToBits(d, x)
      ..shiftImmediate(.sar, d, 63)
      ..complement(_other)
      ..binary(.xor, d, _other);
    if (direction != .down && direction != .up) return a.bind(inRange);
    a
      ..jump(done)
      ..bind(inRange);
    _fromInt(whole, d);
    _stepOver(d, direction, x, whole);
    a.bind(done);
  }

  /// Moves the word [d], which is [whole], to the other side of [x] if it is on
  /// the wrong one. The comparison sets the carry for that.
  void _stepOver(int d, Rounding direction, int x, int whole) {
    if (direction == .down) {
      a
        ..sse(.ucomisd, x, whole)
        ..binaryImmediate(.sbb, d, 0);
    } else {
      a
        ..sse(.ucomisd, whole, x)
        ..binaryImmediate(.adc, d, 0);
    }
  }

  /// Makes [to] what is as far as one half from [x], away from zero. This adds
  /// the greatest double below that, as the sum rounds up from a half on.
  void _addHalf(int to, int x, int scratch) {
    a
      ..floatToBits(_other, x)
      ..shiftImmediate(.shr, _other, 63)
      ..shiftImmediate(.shl, _other, 63)
      ..constant(scratch, 0x3fdfffffffffffff)
      ..binary(.or, _other, scratch)
      ..bitsToFloat(to, _other)
      ..sse(.addsd, to, x);
  }

  /// ROUNDSD is optional on the baseline target. A double of at least 2^52 is
  /// whole. A smaller one goes through a word, which loses the sign of zero.
  void _round(int d, Rounding direction, ValueId value) {
    final done = CodeLabel(), x = d - _xmm, whole = _floatRight - _xmm;
    if (direction == .nearest) {
      final from = _read(value, d) - _xmm;
      _addHalf(whole, from, _tmp);
      a.sse(.movaps, x, whole);
    } else {
      _into(d, value);
    }
    a
      ..floatToBits(_tmp, x)
      ..lea(_other, const Memory(_tmp, index: _tmp))
      ..shiftImmediate(.shr, _other, 53)
      ..binaryImmediate(.cmp, _other, 1075)
      ..jumpIf(.aboveOrEqual, done)
      ..floatToInt(_other, x);
    _fromInt(whole, _other);
    if (direction == .down || direction == .up) {
      _stepOver(_other, direction, x, whole);
      a.intToFloat(whole, _other);
    }
    a
      ..shiftImmediate(.shr, _tmp, 63)
      ..shiftImmediate(.shl, _tmp, 63)
      ..bitsToFloat(x, _tmp)
      ..sse(.por, x, whole)
      ..bind(done);
  }

  void _subProduct(int d, ValueId id, SubProductI64 op) {
    final SubProductI64(:from, :left, :right) = op;
    if (alloc.constants[right] case final n?
        when X64Assembler.isImmediate(-n)) {
      final base = _read(from, _tmp), index = _read(left, _other);
      final shift = _shift(-n);
      if (shift != null && shift <= 3) {
        a.lea(d, Memory(base, index: index, shift: shift));
      } else if (shift != null &&
          base != index &&
          (index == _other || alloc.consumesWord(left, id))) {
        a.shiftImmediate(.shl, index, shift);
        if (d == base) return a.binary(.add, d, index);
        if (d == index) return a.binary(.add, d, base);
        a.lea(d, Memory(base, index: index));
      } else if (shift == 4) {
        a
          ..lea(_other, Memory(index, index: index))
          ..lea(d, Memory(base, index: _other, shift: 3));
      } else {
        a.imulImmediate(_other, index, -n);
        a.lea(d, Memory(base, index: _other));
      }
    } else {
      if (_shift(alloc.constants[right]) case final shift?) {
        _copy(_other, _read(left, _other));
        a.shiftImmediate(.shl, _other, shift);
      } else {
        _multiply(_other, left, right);
      }
      _into(d, from);
      a.binary(.sub, d, _other);
    }
  }
}
