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
        if (_signed(op) case (final value, final by, final bits)?) {
          final lanes = _rounded(value);
          return lanes == null ? null : _withSign(lanes, by, bits);
        }
      case null:
    }
    final doubles = _doublesOf(v);
    if (doubles == null) return null;
    final (low, high) = doubles;
    return _inTrip(
      _add(
        _trip,
        ShuffleLanes(
          _add(_trip, NarrowLanes(low)),
          _add(_trip, NarrowLanes(high)),
          _lowHalves,
        ),
      ),
    );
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
        if (_signed(op) case (final value, final by, final bits)?) {
          final lanes = _exact(value);
          return lanes == null ? null : _withSign(lanes, by, bits);
        }
      case null:
    }
    return null;
  });

  _Lanes _withSign(_Lanes lanes, LaneArithmetic by, int bits) {
    final sign = _number(bits >>> 32).id;
    return _inTrip(_add(_trip, BinaryLanes(by, .word32, lanes.id, sign)));
  }

  /// The number that [op] gives another sign, how, and by which bits.
  (ValueId, LaneArithmetic, int)? _signed(WordOp op) {
    const sign = 1 << 63;
    return switch (op) {
      AddI64(:final left, :final right) when _isNumber(right, sign) => (
        left,
        .xor,
        sign,
      ),
      AndI64(:final left, :final right) when _isNumber(right, ~sign) => (
        left,
        .and,
        ~sign,
      ),
      _ => null,
    };
  }

  /// [v] as pairs of doubles, the lower two first.
  (ValueId, ValueId)? _doublesOf(ValueId v) => _doubles.putIfAbsent(v, () {
    (ValueId, ValueId) both(WordOp Function(int half) of) =>
        (_add(_trip, of(0)), _add(_trip, of(1)));
    if (_loop.linear(v)?.steps == 0) {
      final all = _repeatedDoubles[v] ??= _add(
        _ahead,
        RepeatLane(_sum(_loop.linear(v)!, _ahead), .word, floating: true),
      );
      return (all, all);
    }
    if (_exact(v) case final lanes?) {
      return both((half) => WidenLanes(lanes.id, upper: half == 1));
    }
    switch (_loop[v]) {
      case CopyI64(:final value):
        return _doublesOf(value);
      case BinaryF64(:final operation, :final left, :final right):
        final (l, r) = (_doublesOf(left), _doublesOf(right));
        if (l == null || r == null) return null;
        return both(
          (half) => half == 0
              ? BinaryLanes(operation.lanes, .word, l.$1, r.$1)
              : BinaryLanes(operation.lanes, .word, l.$2, r.$2),
        );
      case SqrtF64(:final value):
        final from = _doublesOf(value);
        if (from == null) return null;
        return both((half) => RootLanes(half == 0 ? from.$1 : from.$2, .word));
      default:
        return null;
    }
  });
}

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
