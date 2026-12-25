part of '../dartc_x86_64.dart';

/// Arithmetic that reads a word of the frame or of an object where it is, which
/// is shorter than a load and leaves the scratch registers alone.
extension on _Emitter {
  // XMM15 is reserved for the emitter. MOVUPS permits an unaligned
  // address and MOVSD writes exactly the last word of an odd run.
  int _clear(List<(ValueId, WordOp)> ops, int i, InitializeWord first) {
    var j = i;
    while (j < ops.length) {
      final op = ops[j].$2;
      if (op is! InitializeWord ||
          op.address != first.address ||
          op.offset != first.offset + 8 * (j - i) ||
          _immediate(op.value) != 0) {
        break;
      }
      j++;
    }
    if (j - i < 2) return i;
    final zero = _floatTemp - _xmm;
    final base = _read(first.address, _tmp);
    final offset = alloc.offsetOf(first.address, first.offset);
    Memory at(int k) => Memory(base, offset: offset + 8 * (k - i));
    a.sse(.pxor, zero, zero);
    for (var k = i; k + 1 < j; k += 2) {
      a.storeVector(zero, at(k));
    }
    if ((j - i).isOdd) a.store(zero, at(j - 1), float: true);
    return j;
  }

  Memory? _slotOf(ValueId value) => switch (alloc.locations[value]) {
    final at? when !at.isRegister => _slot(at),
    _ => null,
  };

  void _apply(Alu op, int d, ValueId value, {bool narrow = false}) {
    if (_slotOf(value) case final at?) {
      a.binaryFrom(op, d, at, narrow: narrow);
    } else {
      a.binary(op, d, _read(value, _other), narrow: narrow);
    }
  }

  void _moveIf(
    X64Condition holds,
    int d,
    ValueId value, {
    bool narrow = false,
  }) {
    if (_slotOf(value) case final at?) {
      a._memory(0x0f40 | holds.bits, d, at, wide: !narrow);
    } else {
      a.moveIf(holds, d, _read(value, _other), narrow: narrow);
    }
  }

  void _compareTo(ValueId value, int bits, {required bool narrow}) {
    if (_slotOf(value) case final at?) {
      a._compareToWord(at, bits, narrow: narrow);
    } else {
      final n = _read(value, _tmp);
      bits == 0
          ? a.test(n, n, narrow: narrow)
          : a.binaryImmediate(.cmp, n, bits, narrow: narrow);
    }
  }

  X64Condition _compareWords(CompareI64 op) {
    final l = op.left, r = op.right;
    // An immediate is compared as the right operand, in reversed order.
    if (_immediate(l) != null && _immediate(r) == null) {
      return switch (_compareWords(switch (op) {
        EqualI64() => EqualI64(r, l),
        SignedLessI64() => SignedLessI64(r, l),
        UnsignedLessI64() => UnsignedLessI64(r, l),
      })) {
        .less => .greater,
        .below => .above,
        final equal => equal,
      };
    }
    final flagged = op is EqualI64 && _zero == (l, a.offset);
    final narrow = _isNarrow(l) && _isNarrow(r);
    if (_immediate(r) case final bits?) {
      if (bits != 0 || !flagged) _compareTo(l, bits, narrow: narrow);
    } else if (_slotOf(l) case final at? when _slotOf(r) == null) {
      a.binaryAt(.cmp, at, _read(r, _other), narrow: narrow);
    } else {
      _apply(.cmp, _read(l, _tmp), r, narrow: narrow);
    }
    return switch (op) {
      EqualI64() => .equal,
      // Neither is negative as a whole word.
      SignedLessI64() => narrow ? .below : .less,
      UnsignedLessI64() => .below,
    };
  }

  /// Loads [id], which [ops] has at [j], unless the next operation is the only
  /// one to use it and can read it from [source] itself. Returns the index of
  /// the last operation that this did.
  int _loadFrom(
    Memory source,
    ValueId id,
    AccessWidth width,
    List<(ValueId, WordOp)> ops,
    int j,
  ) {
    if (alloc.uses(id) == 1 && j + 1 < ops.length) {
      if (width == .word) {
        final folded = _arithmeticAt(id, source, ops, j);
        if (folded != j) return folded;
      } else if (ops[j + 1] case (final word, SignExtendI32(:final value))
          when value == id && width == .word32 && alloc.uses(word) != 0) {
        final at = alloc.locations[word]!;
        final d = at.isRegister ? at.register : _tmp;
        a.loadSigned(d, source);
        if (!at.isRegister) _store(d, at);
        return j + 1;
      }
    }
    final at = alloc.locations[id]!;
    final double = alloc.doubles.contains(id);
    final d = at.isRegister ? at.register : (double ? _floatTemp : _tmp);
    double
        ? a.load(d - _xmm, source, float: true)
        : a.loadWidth(width, d, source);
    if (!at.isRegister) _store(d, at);
    return j;
  }

  /// Folds the field read at [j] into its only use, the arithmetic after it,
  /// and returns the index of that.
  int _arithmeticAt(
    ValueId field,
    Memory source,
    List<(ValueId, WordOp)> ops,
    int j,
  ) {
    final (out, op) = ops[j + 1];
    final other = otherThanInMemory(op, field);
    final place = alloc.locations[out];
    if (other == null ||
        alloc.constants.containsKey(other) ||
        place == null ||
        !place.isRegister) {
      return j;
    }
    final d = place.register;
    if (d == source.base || d == source.index) return j;
    if (op is BinaryF64) {
      if (!alloc.doubles.contains(field)) return j;
      _into(d, other);
      a.sseAt(op.operation.opcode, d - _xmm, source);
      return j + 1;
    }
    if (alloc.locations[other] != place) return j;
    if (op is MulI64) {
      a.multiplyAt(d, source);
    } else {
      final Alu kind = switch (op) {
        AddI64() => .add,
        SubI64() => .sub,
        AndI64() => .and,
        OrI64() => .or,
        _ => .xor,
      };
      a.binaryFrom(kind, d, source);
    }
    return j + 1;
  }
}
