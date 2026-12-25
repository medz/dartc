part of 'widen.dart';

/// Numbers of 32 bits, which a trip reads, computes with as doubles and rounds.
/// Four are in lanes, or as doubles two in each of a pair. For one operation on
/// numbers that are singles, rounding its double gives what the operation on
/// singles does, since a double has more than twice the bits.
extension on _Widening {
  /// What [v] is after rounding.
  _Lanes? _rounded(ValueId v) {
    if (_exact(v) case final lanes?) return lanes;
    switch (_loop[v]) {
      case CopyI64(:final value):
        return _rounded(value);
      case BinaryF64(:final operation, :final left, :final right):
        final (l, r) = (_exact(left), _exact(right));
        if (l == null || r == null) break;
        return _inTrip(
          _add(_trip, BinaryLanes(operation.lanes, .word32, l.id, r.id)),
        );
      case SqrtF64(:final value):
        final lanes = _exact(value);
        if (lanes == null) break;
        return _inTrip(_add(_trip, RootLanes(lanes.id, .word32)));
      case final op?:
        if (_signed(op, _rounded) case final lanes?) return lanes;
      case null:
    }
    final doubles = _doublesOf(v);
    if (doubles == null) return null;
    final _Doubles(:low, :high) = _halves(
      NarrowLanes(doubles.low),
      NarrowLanes(doubles.high),
    );
    return _inTrip(_add(_trip, ShuffleLanes(low, high, _lowHalves)));
  }

  /// The singles that [v] is without rounding.
  _Lanes? _exact(ValueId v) => _singles.putIfAbsent(v, () {
    switch (_loop[v]) {
      case CopyI64(:final value):
        return _exact(value);
      case ConvertFloat(:final value, narrow: false):
        return _inLanes(value, floating: true);
      case ConstI64(:final bits):
        final number = (ByteData(8)..setInt64(0, bits)).getFloat64(0);
        final single = ByteData(4)..setFloat32(0, number);
        if (single.getFloat32(0) != number) return null;
        return _number(single.getUint32(0));
      case final op?:
        return _signed(op, _exact);
      case null:
        return null;
    }
  });

  /// What [op] does to the sign of a number, by the lanes that [of] gives for
  /// it, or null if it does something else.
  _Lanes? _signed(WordOp op, _Lanes? Function(ValueId) of) {
    const sign = 1 << 63;
    final (value, by, bits) = switch (op) {
      AddI64(:final left, :final right) when _isNumber(right, sign) => (
        left,
        LaneArithmetic.xor,
        sign,
      ),
      AndI64(:final left, :final right) when _isNumber(right, ~sign) => (
        left,
        LaneArithmetic.and,
        ~sign,
      ),
      _ => (null, LaneArithmetic.and, 0),
    };
    final lanes = value == null ? null : of(value);
    if (lanes == null) return null;
    final mask = _number(bits >>> 32).id;
    return _inTrip(_add(_trip, BinaryLanes(by, .word32, lanes.id, mask)));
  }

  /// [v] as doubles, two of them in each half.
  _Doubles? _doublesOf(ValueId v) => _doubles.putIfAbsent(v, () {
    if (_loop.linear(v)?.steps == 0) {
      final all = _repeatedDoubles[v] ??= _add(
        _ahead,
        RepeatLane(_sum(_loop.linear(v)!, _ahead), .word, floating: true),
      );
      return _Doubles(all, all);
    }
    if (_exact(v) case _Lanes(:final id)) {
      return _halves(WidenLanes(id, upper: false), WidenLanes(id, upper: true));
    }
    switch (_loop[v]) {
      case CopyI64(:final value):
        return _doublesOf(value);
      case BinaryF64(
        operation: FloatArithmetic(:final lanes),
        :final left,
        :final right,
      ):
        final (l, r) = (_doublesOf(left), _doublesOf(right));
        if (l == null || r == null) return null;
        return _halves(
          BinaryLanes(lanes, .word, l.low, r.low),
          BinaryLanes(lanes, .word, l.high, r.high),
        );
      case SqrtF64(:final value):
        final from = _doublesOf(value);
        if (from == null) return null;
        return _halves(RootLanes(from.low, .word), RootLanes(from.high, .word));
      default:
        return null;
    }
  });

  _Doubles _halves(WordOp low, WordOp high) =>
      _Doubles(_add(_trip, low), _add(_trip, high));
}

/// The lanes with the lower two of four doubles and those with the others.
final class _Doubles(final ValueId low, final ValueId high);

/// The order of lanes that joins the lower halves of two.
const _lowHalves = 0x44;

extension on FloatArithmetic {
  LaneArithmetic get lanes => switch (this) {
    .add => .addFloating,
    .subtract => .subtractFloating,
    .multiply => .multiplyFloating,
    .divide => .divideFloating,
  };
}
