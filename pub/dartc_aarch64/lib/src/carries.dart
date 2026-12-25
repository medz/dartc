part of 'emitter.dart';

extension on FunctionEmitter {
  /// Has the sum at [i] tell the comparison after it whether it went over 64
  /// bits.
  bool _sumWithCarry(List<(ValueId, WordOp)> defs, int i) {
    final (sum, op) = defs[i];
    if (op is! AddI64 || i + 1 == defs.length) return false;
    final AddI64(:left, :right) = op;
    final constants = _allocation.constants;
    if (defs[i + 1].$2 case UnsignedLessI64(left: final tested, right: final of)
        when tested == sum &&
            (of == left || of == right) &&
            _allocation.uses(defs[i + 1].$1) != 0 &&
            !constants.containsKey(left) &&
            !constants.containsKey(right) &&
            !_allocation.doubles.contains(sum)) {
      final d = _target(sum), n = _read(left, _left), m = _read(right, _right);
      _words.add(settingAddFlags(addRegisters(d, n, m)));
      _write(sum, d);
      _flags = {(Condition.lo, sum, of): .hs};
      return true;
    }
    return false;
  }

  /// Adds one to a word where a comparison without signs holds, and another
  /// word if that is all that the sum is for.
  int? _addCarry(List<(ValueId, WordOp)> defs, int i) {
    final carry = _allocation.carry(defs, i);
    if (carry == null) return null;
    final holds = _compare(carry.test);
    final d = _target(carry.sum), n = _read(carry.word, _left);
    final other = carry.other;
    if (other == null) {
      _words.add(selectIncrement(d, n, n, holds.inverse));
    } else {
      final m = _read(other, _right);
      // The carry of a sum. A comparison leaves the opposite.
      if (holds == .hs) {
        _words.add(addWithCarry(d, n, m));
      } else {
        _words
          ..add(selectIncrement(_left, n, n, holds.inverse))
          ..add(addRegisters(d, _left, m));
      }
    }
    _write(carry.sum, d);
    return carry.next - i;
  }
}
