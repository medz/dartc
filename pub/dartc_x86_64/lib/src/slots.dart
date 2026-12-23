part of '../dartc_x86_64.dart';

/// Arithmetic that reads a word of the frame where it is, which is shorter
/// than a load and leaves the scratch registers alone.
extension on _Emitter {
  Memory? _slotOf(ValueId value) => switch (alloc.locations[value]) {
    final at? when !at.isRegister => _slot(at),
    _ => null,
  };

  void _apply(Alu op, int d, ValueId value, {bool narrow = false}) {
    if (_slotOf(value) case final at?) {
      a._memory(op.bits << 3 | 3, d, at, wide: !narrow);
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
}
