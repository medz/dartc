part of 'widen.dart';

/// Which lanes meet a condition, all of whose bits are then set, or if it does
/// not hold the others. It can be about doubles.
final class _Mask(
  final ValueId lanes, {
  required final bool holds,
  required final bool floating,
});

/// Choices between lanes, and what trips add up or pick in them.
extension on _Widening {
  _Mask? _compare(Comparison op) {
    final Comparison(:left, :right) = op;
    if (_masks[left] case final mask?) {
      return op is EqualI64 && _isZero(right)
          ? _Mask(mask.lanes, holds: !mask.holds, floating: mask.floating)
          : null;
    }
    if (!_lanes.containsKey(left) && !_lanes.containsKey(right)) return null;
    final floating = op is CompareF64;
    final l = _inLanes(left, floating: floating);
    final r = _inLanes(right, floating: floating);
    if (l == null || r == null) return null;
    final ValueId lanes;
    if (op is CompareF64) {
      final LaneArithmetic test = switch (op) {
        EqualF64() => .equalFloating,
        LessF64(orEqual: true) => .lessOrEqualFloating,
        LessF64() => .lessFloating,
      };
      lanes = _add(_trip, BinaryLanes(test, _width, l.id, r.id));
    } else {
      final signed = _agree(l, r);
      if (signed == null) return null;
      lanes = op is EqualI64
          ? _add(_trip, BinaryLanes(.equal, _width, l.id, r.id))
          : _above(r, l, unsigned: op is UnsignedLessI64 || !signed);
    }
    return _Mask(lanes, holds: true, floating: floating);
  }

  bool _isZero(ValueId v) => _isNumber(v, 0);

  bool _isNumber(ValueId v, int number) => switch (_loop[v]) {
    ConstI64(:final bits) => bits == number,
    _ => false,
  };

  /// Whether the words behind both are numbers of an element with a sign, or of
  /// one without. Null if they are neither or the processor has no order for
  /// them. What a word from outside the loop is shows before the first trip.
  bool? _agree(_Lanes left, _Lanes right) {
    if (_width == .word) return _orders.words ? true : null;
    for (final asks in [false, true]) {
      for (final signed in [true, false]) {
        if (!_fits(left, signed, asks) || !_fits(right, signed, asks)) continue;
        for (final _Lanes(:range, :fixed) in [left, right]) {
          if (range == null) {
            _within.add((fixed!, _numbersOf(signed: signed).$1));
          }
        }
        return signed;
      }
    }
    return null;
  }

  bool _fits(_Lanes lanes, bool signed, bool asks) {
    final (least, most) = _numbersOf(signed: signed);
    return switch (lanes.range) {
      (final a, final b) => least <= a && b <= most,
      null => asks && lanes.fixed != null,
    };
  }

  /// The lanes in which [left] is above [right].
  ValueId _above(_Lanes left, _Lanes right, {required bool unsigned}) {
    final turns = unsigned && !_orders.unsigned;
    final (l, r) = turns ? (_turn(left), _turn(right)) : (left.id, right.id);
    final LaneArithmetic order = unsigned && !turns
        ? .greaterUnsigned
        : .greater;
    return _add(_trip, BinaryLanes(order, _width, l, r));
  }

  /// Exchanges the numbers from half of all on with those below, so that both
  /// orders become the other one.
  ValueId _turn(_Lanes lanes) => _turned[lanes.id] ??= _add(
    lanes.isAhead ? _ahead : _trip,
    BinaryLanes(.xor, _width, lanes.id, _middle),
  );

  ValueId get _middle => _number(1 << 8 * _width.bytes - 1).id;

  _Lanes? _choose(
    _Mask? mask,
    _Lanes? Function(bool floating) ifTrue,
    _Lanes? Function(bool floating) ifFalse,
  ) {
    if (mask == null) return null;
    final a = ifTrue(mask.floating), b = ifFalse(mask.floating);
    if (a == null || b == null) return null;
    final (yes, no) = mask.holds ? (a, b) : (b, a);
    return _inTrip(
      _add(
        _trip,
        no.range == (0, 0)
            ? BinaryLanes(.and, _width, mask.lanes, yes.id)
            : SelectLanes(mask.lanes, yes.id, no.id),
      ),
      switch ((yes.range, no.range)) {
        ((final a, final b), (final c, final d)) => (
          a < c ? a : c,
          b < d ? d : b,
        ),
        _ => null,
      },
    );
  }

  /// Whether the lanes of a trip can hold what four vectors make of [sum].
  bool _staysInLanes(_Sum sum) =>
      _width == .word ||
      sum.fold != .add ||
      4 * (sum.most ?? 1 << 32) < 1 << 8 * _width.bytes;

  bool _accumulate(_Sum sum) {
    if (sum.fold.picks) return _pick(sum);
    if (_width != .word && sum.fold == .add) {
      final parts = _addends(sum, sum.next);
      (_added[sum] ??= []).addAll(parts ?? const []);
      return parts != null && parts.every((p) => _agree(p, p) != null);
    }
    final added = _addedTo(sum, sum.next);
    if (added == null) return false;
    if (_width != .word) {
      final signed = _agree(added, added);
      if (signed == null) return false;
      _signs[sum] = signed;
    }
    final part = _names.value();
    (_sums[sum] ??= []).add(
      _Part(
        part,
        first: _number(sum.fold.none).id,
        next: _add(_trip, BinaryLanes(sum.fold.lanes, _width, part, added.id)),
      ),
    );
    return true;
  }

  /// All that a trip adds one after the other up to [v], since the lanes of
  /// narrow elements have no room for more than one.
  List<_Lanes>? _addends(_Sum sum, ValueId v) {
    if (v == sum.parameter) return const [];
    switch (_loop[v]) {
      case CopyI64(:final value):
        return _addends(sum, value);
      case AddI64(:final left, :final right):
        final (way, other) = _split(sum, left, right);
        final before = _addends(sum, way), added = _inLanes(other);
        return before == null || added == null ? null : [...before, added];
      default:
        final added = _addedTo(sum, v);
        return added == null ? null : [added];
    }
  }

  /// The one of two operands that leads to what [sum] was, and the other one.
  (ValueId, ValueId) _split(_Sum sum, ValueId left, ValueId right) =>
      left == sum.parameter || sum.nodes.contains(left)
      ? (left, right)
      : (right, left);

  /// What a trip adds on the way to [v], which is the parameter itself if it
  /// adds nothing.
  _Lanes? _addedTo(_Sum sum, ValueId v) =>
      switch (_ways[v] ?? _addedOn(sum, v)) {
        final added? => _ways[v] = added,
        null => null,
      };

  _Lanes? _addedOn(_Sum sum, ValueId v) {
    if (v == sum.parameter) return _number(sum.fold.none);
    _Lanes? before(ValueId v) => _addedTo(sum, v);
    switch (_loop[v]) {
      case CopyI64(:final value):
        return before(value);
      case SelectI64(:final condition, :final ifTrue, :final ifFalse):
        final mask = _masks[condition];
        return _choose(mask, (_) => before(ifTrue), (_) => before(ifFalse));
      case final op:
        final [left, right] = op!.inputs;
        final (way, other) = _split(sum, left, right);
        final added = _inLanes(other);
        if (way == sum.parameter || added == null) return added;
        final all = before(way);
        return all == null ? null : _combine(_trip, sum.fold.lanes, all, added);
    }
  }

  /// Carries the least or the greatest number so far in each lane.
  bool _pick(_Sum sum) {
    final condition = _loop[_loop.test(_choiceOf(sum.next)).$1]! as CompareI64;
    final CompareI64(:left, :right) = condition;
    final first = _inLanes(_loop.entered[sum.parameter]!)!;
    final read = _inLanes(left == sum.parameter ? right : left);
    if (read == null) return false;
    final signed = _agree(first, read);
    if (signed == null || sum.unsigned && _width != .word) return false;
    final unsigned = sum.unsigned || !signed;
    _signs[sum] = !unsigned;
    final turns = unsigned && !_orders.unsigned;
    final part = _names.value();
    final next = turns ? _turn(read) : read.id;
    (_sums[sum] ??= []).add(
      _Part(
        part,
        first: turns ? _turn(first) : first.id,
        next: _fold(sum, _trip, part, next),
      ),
    );
    return true;
  }

  ValueId _choiceOf(ValueId v) => switch (_loop[v]) {
    CopyI64(:final value) => _choiceOf(value),
    SelectI64(:final condition) => condition,
    final op => throw StateError('No choice: $op'),
  };

  /// The lanes in which the parts of [sum] are.
  AccessWidth _partsOf(_Sum sum) => _added.containsKey(sum) ? .word : _width;

  /// Two parts of [sum] in lanes as one.
  ValueId _fold(_Sum sum, List<(ValueId, WordOp)> out, ValueId a, ValueId b) {
    if (!sum.fold.picks) {
      return _add(out, BinaryLanes(sum.fold.lanes, _partsOf(sum), a, b));
    }
    final unsigned = !_signs[sum]! && _orders.unsigned;
    final LaneArithmetic order = unsigned ? .greaterUnsigned : .greater;
    final above = _add(out, BinaryLanes(order, _width, b, a));
    return _add(
      out,
      sum.fold == .most ? SelectLanes(above, b, a) : SelectLanes(above, a, b),
    );
  }

  /// Adds up the elements of a trip in words, first in their own lanes those
  /// that fit there together. Those with a sign first move up by half of the
  /// numbers that their width has.
  void _addAcross(_Sum sum, List<_Lanes> added) {
    final groups = [added.first];
    for (final lanes in added.skip(1)) {
      if (_fitsInOne(groups.last, lanes)) {
        groups.last = _combine(_trip, .add, groups.last, lanes);
      } else {
        groups.add(lanes);
      }
    }
    final words = <ValueId>[];
    var over = 0;
    for (final group in groups) {
      var lanes = group.id;
      if (!_fits(group, false, false) && _agree(group, group)!) {
        lanes = _add(_trip, BinaryLanes(.xor, _width, lanes, _middle));
        over += (8 ~/ _width.bytes) << 8 * _width.bytes - 1;
      }
      words.add(_add(_trip, SumHalves(lanes, _width)));
    }
    if (over != 0) {
      // Not from what the trips carry, which would make the next one wait.
      final by = _add(_ahead, RepeatLane(_add(_ahead, ConstI64(over)), .word));
      words.last = _add(_trip, BinaryLanes(.subtract, .word, words.last, by));
    }
    _sums[sum] = [
      for (final added in words)
        if (_names.value() case final part)
          _Part(
            part,
            first: _number(0).id,
            next: _add(_trip, BinaryLanes(.add, .word, part, added)),
          ),
    ];
  }

  bool _fitsInOne(_Lanes a, _Lanes b) {
    if ((a.range, b.range) case ((final a, final b), (final c, final d))) {
      return [true, false].any((signed) {
        final (least, most) = _numbersOf(signed: signed);
        return least <= a + c && b + d <= most;
      });
    }
    return false;
  }

  /// The sum after the wide loop, which adds up from [start].
  ValueId _total(_Sum sum, ValueId start, List<(ValueId, WordOp)> out) {
    final lanes = _sums[sum]!
        .map((s) => s.next)
        .reduce((a, b) => _fold(sum, out, a, b));
    if (_partsOf(sum) != .word) {
      final all = _lowest(sum, lanes, out);
      return sum.fold.picks ? all : _add(out, _inWords(sum, start, all, out));
    }
    final words = [
      if (!sum.fold.picks) start,
      for (final i in [0, 1]) _add(out, LaneWord(lanes, i)),
    ];
    return words.reduce((a, b) => _add(out, _inWords(sum, a, b, out)));
  }

  WordOp _inWords(
    _Sum sum,
    ValueId a,
    ValueId b,
    List<(ValueId, WordOp)> out,
  ) => switch (sum.fold) {
    .add => AddI64(a, b),
    .and => AndI64(a, b),
    .or => OrI64(a, b),
    .xor => XorI64(a, b),
    .least || .most => _picked(sum, a, b, out),
  };

  WordOp _picked(_Sum sum, ValueId a, ValueId b, List<(ValueId, WordOp)> out) {
    final less = _add(
      out,
      sum.unsigned ? UnsignedLessI64(a, b) : SignedLessI64(a, b),
    );
    return sum.fold == .most ? SelectI64(less, b, a) : SelectI64(less, a, b);
  }

  /// Folds each half of [lanes] into the other one until one element is left.
  ValueId _lowest(_Sum sum, ValueId lanes, List<(ValueId, WordOp)> out) {
    var all = lanes;
    for (var half = 8; half >= _width.bytes; half ~/= 2) {
      all = _fold(sum, out, all, _add(out, HighLanes(all, half)));
    }
    final signed = _signs[sum]!;
    if (sum.fold.picks && !signed && !_orders.unsigned) {
      all = _add(out, BinaryLanes(.xor, _width, all, _middle));
    }
    final word = _add(out, LaneWord(all, 0));
    final free = 64 - 8 * _width.bytes;
    final high = _add(out, ShiftLeftI64(word, _add(out, ConstI64(free))));
    return _add(out, ShiftRightI64(high, free, signed: signed));
  }
}
