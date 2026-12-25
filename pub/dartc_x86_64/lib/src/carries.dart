part of '../dartc_x86_64.dart';

extension on _Emitter {
  void _multiplyBoth(ValueId low, ValueId high, MulI64 op) {
    _multiplyHigh(_dx, op.left, op.right);
    if (alloc.locations[low] != const Location.inRegister(_dx)) {
      _write(low, _ax);
      return _write(high, _dx);
    }
    _copy(_tmp, _dx);
    _copy(_dx, _ax);
    _write(high, _tmp);
  }

  /// Adds one to a word where a comparison without signs holds, which leaves
  /// that in the carry. The sum that it tests to have gone over 64 bits, if it
  /// is the operation before, has done so already.
  int? _carry(List<(ValueId, WordOp)> ops, int i) {
    final (id, op) = ops[i];
    final summed = op is AddI64 && !_narrow.contains(id);
    if (!summed && op is! UnsignedLessI64 || !alloc.needed(id, op)) return null;
    var j = i;
    if (summed) {
      do {
        j++;
      } while (j < ops.length && !alloc.needed(ops[j].$1, ops[j].$2));
      if (j == ops.length) return null;
    }
    final carry = alloc.carry(ops, j);
    if (carry == null) return null;
    final UnsignedLessI64(:left, :right) = carry.test;
    if (op is AddI64) {
      final AddI64(left: one, right: other) = op;
      if (left != id || right != one && right != other) return null;
      final place = alloc.locations[id]!;
      final d = place.isRegister ? place.register : _tmp;
      _add(d, one, other, narrow: false, carries: true);
      if (!place.isRegister) _store(d, place);
    } else {
      _apply(.cmp, _read(left, _tmp), right, narrow: false);
    }
    final place = alloc.locations[carry.sum]!;
    final d = place.isRegister ? place.register : _tmp;
    final (:word, :other, sum: _, test: _, next: _) = carry;
    if (other == null) {
      _into(d, word);
      a.binaryImmediate(.adc, d, 0);
    } else {
      final turned = alloc.locations[other] == Location.inRegister(d);
      _into(d, turned ? other : word);
      _apply(.adc, d, turned ? word : other, narrow: false);
    }
    if (!place.isRegister) _store(d, place);
    return carry.next;
  }

  /// Adds one to a word where a condition the carry can hold is met, or
  /// where it is not. No other operation reads the sum.
  bool _countIf(int d, ValueId sum, AddI64 add, SelectI64 choice) {
    final SelectI64(:condition, :ifTrue, :ifFalse) = choice;
    final word = add.left;
    if (_immediate(add.right) != 1 ||
        d >= _xmm ||
        (ifTrue, ifFalse) != (sum, word) && (ifTrue, ifFalse) != (word, sum)) {
      return false;
    }
    final bool carries;
    switch (alloc.comparisons[condition]) {
      case EqualI64(:final left, :final right) when _immediate(right) == 0:
        a.binaryImmediate(.cmp, _read(left, _tmp), 1);
        carries = true;
      case null:
        a.binaryImmediate(.cmp, _read(condition, _tmp), 1);
        carries = false;
      default:
        return false;
    }
    _into(d, word);
    carries == (ifTrue == sum)
        ? a.binaryImmediate(.adc, d, 0)
        : a.binaryImmediate(.sbb, d, -1);
    return true;
  }
}
