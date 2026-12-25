part of 'widen.dart';

/// Shifts, and the numbers that words in lanes can be.
extension on _Widening {
  void _shiftLeft(ValueId id, ValueId left, int by) {
    final lanes = _lanes[left];
    if (lanes == null) return;
    _raised[id] = (lanes, by);
    // Two words at once would save little, and most loops over them are short.
    if (_width == .word || by < 1 || by >= 8 * _width.bytes) return;
    _lanes[id] = _inTrip(
      _shifted(.left, lanes, by),
      _times(lanes.range, (1 << by, 1 << by)),
    );
  }

  void _shiftRight(ValueId id, ShiftRightI64 op) {
    final ShiftRightI64(:value, bits: by, :signed) = op;
    if (_lanes[value] case final lanes?) {
      final shift = _wayRight(lanes, by);
      if (shift != null) {
        _lanes[id] = _inTrip(_shifted(shift, lanes, by), switch (lanes.range) {
          (final a, final b) when signed || a >= 0 => (a >> by, b >> by),
          _ => null,
        });
        return;
      }
    }
    final (lanes, raised) = _raised[value] ?? (null, 0);
    // Both keep the low part of the word and only extend it.
    final free = 64 - by - 8 * _width.bytes;
    if (lanes == null || raised != by || free < 0) return;
    final range = free == 0 ? _numbersOf(signed: signed) : null;
    _lanes[id] = _inTrip(lanes.id, range);
  }

  /// The shift that gives the low part of what a word becomes, whose bits above
  /// the lane then have to be zeros or copies of the sign.
  LaneShift? _wayRight(_Lanes lanes, int by) {
    if (_width == .word || by < 1 || by >= 8 * _width.bytes) return null;
    if (_fits(lanes, false, false)) return .right;
    return _width != .byte && _fits(lanes, true, false) ? .rightSigned : null;
  }

  /// Bytes move with their neighbours, whose bits then go.
  ValueId _shifted(LaneShift shift, _Lanes lanes, int by) {
    final width = _width == .byte ? AccessWidth.half : _width;
    final count = _add(_ahead, ConstI64(by));
    final moved = _add(_trip, ShiftLanes(shift, lanes.id, count, width: width));
    if (_width != .byte) return moved;
    final own = _number(shift == .left ? 0xff << by & 0xff : 0xff >> by);
    return _add(_trip, BinaryLanes(.and, .byte, moved, own.id));
  }

  /// What [mask] leaves of [value], if it has all bits of a lane.
  _Lanes? _masked(ValueId value, int mask) {
    final (_, own) = _numbersOf(signed: false);
    final lanes = mask & own == own ? _lanes[value] : null;
    return switch (lanes?.range) {
      _ when lanes == null => null,
      (>= 0, final most) when most <= mask => lanes,
      _ => _inTrip(lanes.id, mask < 0 ? null : (0, mask)),
    };
  }

  /// All products of two numbers in these ranges, if words have room for them.
  _Range? _times(_Range? left, _Range? right) {
    if (left == null || right == null) return null;
    int bits(_Range range) {
      final (a, b) = (range.$1.bitLength, range.$2.bitLength);
      return a < b ? b : a;
    }

    if (bits(left) + bits(right) > 61) return null;
    final all = [
      for (final a in [left.$1, left.$2])
        for (final b in [right.$1, right.$2]) a * b,
    ]..sort();
    return (all.first, all.last);
  }

  /// The sums of two numbers in these ranges.
  _Range? _plus(_Range? left, _Range? right) {
    if (left == null || right == null) return null;
    const most = 1 << 61;
    final ((a, b), (c, d)) = (left, right);
    return [a, b, c, d].every((n) => -most <= n && n <= most)
        ? (a + c, b + d)
        : null;
  }
}
