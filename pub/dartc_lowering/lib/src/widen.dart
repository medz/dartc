import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';

part 'counted_loop.dart';

/// Runs the trips of loops over elements several at a time where nothing can
/// tell. A loop with steps of sixteen bytes, or of several times that where
/// each step of a sum waits for the last, goes before the one there is, which
/// still does what is left. It runs only while every test of the trips it
/// takes together holds and one more trip follows, so each failure comes from
/// the loop that was there, with all that the trips before it wrote.
LirFunction widenLoops(LirFunction function) {
  if (function.signature.changes != null) return function;
  final loops = function.dominators.loops;
  if (loops.isEmpty) return function;
  final wide = [
    for (final MapEntry(key: header, value: body) in loops.entries)
      if (!body.any((b) => b != header && loops.containsKey(b)))
        ?_Loop.at(function, header, body),
  ];
  if (wide.isEmpty) return function;
  final names = _Names(function.valueLimit, function.blockLimit);
  final ways = {
    for (final loop in wide) loop.before.id: _Widening(loop, names).build(),
  };
  return LirFunction(function.declaration, [
    for (final b in function.blocks) ...ways[b.id] ?? [b],
  ], signature: function.signature);
}

final class _Names(var int _value, var int _block) {
  ValueId value() => ValueId(_value++);
  BlockId block() => BlockId(_block++);
}

/// Where a trip reads or writes one element.
typedef _Access = ({_Linear place, bool writes});

/// One part of a sum: what it starts from, the parameter that carries it and
/// what a trip makes of that.
typedef _Part = ({ValueId first, ValueId part, ValueId next});

/// The loop that takes several trips of [_loop] together.
final class _Widening(final _Loop _loop, final _Names _names) {
  /// What the loop reads that no trip changes, and what each trip does.
  final _ahead = <(ValueId, WordOp)>[], _trip = <(ValueId, WordOp)>[];
  final _fixed = <ValueId, ValueId>{};

  /// Where each access begins before the loop.
  final _bases = <(_Linear, ValueId)>[];
  final _moved = <ValueId, ValueId>{};
  final _repeated = <(ValueId, bool), ValueId>{};
  final _lanes = <ValueId, ValueId>{};

  /// Lanes that are to be shifted left by a number of bits.
  final _raised = <ValueId, (ValueId, int)>{};

  /// Words that are nothing but one narrow element, and whether it has a sign.
  final _elements = <ValueId, bool>{};
  final _accesses = <_Access>[];
  late final AccessWidth _width;

  /// How many times sixteen bytes a trip takes, and which of these come next.
  /// A processor can start four additions before the first one is done, which
  /// a single sum has to wait for. A sum of narrow elements stays one word.
  late final _vectors = switch (_loop.sums.length) {
    1 when _width == .word => 4,
    2 when _width == .word => 2,
    _ => 1,
  };
  var _vector = 0;

  final _sums = <_Sum, List<_Part>>{};

  /// The bytes that each access has moved on by.
  late final _counter = _names.value();

  /// What goes in the place of the block before the loop, or null if one trip
  /// has to follow the other.
  List<BasicBlock<WordOp>>? build() {
    final definitions = _loop.body.expand((b) => b.definitions);
    final ops = definitions.map((d) => d.$2);
    final width =
        ops.whereType<StoreWord>().firstOrNull?.width ??
        ops.whereType<LoadWord>().firstOrNull?.width;
    if (width == null) return null;
    if (_loop.sums.isEmpty && !ops.any((op) => op is StoreWord)) return null;
    _width = width;
    for (; _vector < _vectors; _vector++) {
      _lanes.clear();
      if (!definitions.every((d) => _step(d.$1, d.$2))) return null;
    }
    final distances = <_Linear>[];
    for (final (i, first) in _accesses.indexed) {
      for (final second in _accesses.skip(i + 1)) {
        if (!first.writes && !second.writes) continue;
        final distance = second.place.plus(first.place, -1);
        if (!distance.isNumber) {
          distances.add(distance);
        } else if (_overlaps(distance.number)) {
          return null;
        }
      }
    }
    return _enter(_loop.before, distances);
  }

  /// Whether a trip can reach what the first of two accesses that far apart
  /// does in a later one of those taken together.
  bool _overlaps(int distance) => distance > 0 && distance < 16 * _vectors;

  bool _step(ValueId id, WordOp op) {
    if (_loop.sums.where((s) => s.next == id).firstOrNull case final sum?) {
      return _accumulate(sum);
    }
    switch (op) {
      case RetainReference(:final value):
        _add(_trip, RetainReference(value));
        return !_loop.isInside(value);
      case LoadWord(:final address, :final width, :final offset):
        return _load(id, address, offset, width);
      case StoreWord(:final address, :final value, :final width, :final offset):
        final lanes = _inLanes(value);
        final at = _access(address, offset, width, writes: true);
        if (lanes == null || at == null) return false;
        _add(_trip, StoreLanes(at, lanes, 16 * _vector));
        return true;
      case ShiftLeftI64(:final left, :final right)
          when _lanes.containsKey(left) && _loop[right] is ConstI64:
        _raised[id] = (_lanes[left]!, (_loop[right]! as ConstI64).bits);
        return true;
      case ShiftRightI64(:final value, :final bits, :final signed)
          when _raised.containsKey(value):
        final (lanes, by) = _raised[value]!;
        _lanes[id] = lanes;
        if (64 - bits == 8 * _width.bytes) _elements[id] = signed;
        // Both keep the low part of the word and only extend it.
        return by == bits && 64 - bits >= 8 * _width.bytes;
      case ComputeOp() when op.inputs.any(_lanes.containsKey):
        final made = _compute(op);
        if (made == null) return false;
        _lanes[id] = made;
        if (_width == .word32 && (op is ZeroExtendI32 || op is SignExtendI32)) {
          _elements[id] = op is SignExtendI32;
        }
        return true;
      case ComputeOp():
        return true;
      default:
        return false;
    }
  }

  bool _load(ValueId id, ValueId address, int offset, AccessWidth width) {
    final at = _access(address, offset, width, writes: false);
    if (at == null) return false;
    _lanes[id] = _add(_trip, LoadLanes(at, 16 * _vector));
    _elements[id] = false;
    return true;
  }

  bool _accumulate(_Sum sum) {
    if (_width != .word) return _addAcross(sum);
    final lanes = _inLanes(sum.added);
    if (lanes == null) return false;
    final none = _add(_ahead, ConstI64(sum.op is AndI64 ? -1 : 0));
    final part = _names.value();
    (_sums[sum] ??= []).add((
      first: _add(_ahead, RepeatLane(none, _width)),
      part: part,
      next: _add(_trip, BinaryLanes(_operationOf(sum), _width, part, lanes)),
    ));
    return true;
  }

  /// Adds up the elements of sixteen bytes. Those with a sign first move up by
  /// half of the numbers that their width has.
  bool _addAcross(_Sum sum) {
    var lanes = _lanes[sum.added];
    final signed = _elements[sum.added];
    if (sum.op is! AddI64 || lanes == null || signed == null) return false;
    final half = 1 << 8 * _width.bytes - 1;
    if (signed) {
      final up = _add(_ahead, RepeatLane(_add(_ahead, ConstI64(half)), _width));
      lanes = _add(_trip, BinaryLanes(.xor, _width, lanes, up));
    }
    final part = _names.value();
    var next = _add(_trip, AddI64(part, _add(_trip, SumLanes(lanes, _width))));
    if (signed) {
      final all = _add(_trip, ConstI64(half * (16 ~/ _width.bytes)));
      next = _add(_trip, SubI64(next, all));
    }
    final first = _loop.entered[sum.parameter]!;
    _sums[sum] = [(first: first, part: part, next: next)];
    return true;
  }

  static LaneArithmetic _operationOf(_Sum sum) => switch (sum.op) {
    AndI64() => .and,
    OrI64() => .or,
    XorI64() => .xor,
    _ => .add,
  };

  /// The sum after the wide loop.
  ValueId _total(_Sum sum, List<(ValueId, WordOp)> out) {
    if (_width != .word) return _sums[sum]!.single.next;
    final operation = _operationOf(sum);
    final lanes = _sums[sum]!
        .map((s) => s.next)
        .reduce((a, b) => _add(out, BinaryLanes(operation, _width, a, b)));
    return [
      for (final i in [0, 1]) _add(out, LaneWord(lanes, i)),
    ].fold(
      _loop.entered[sum.parameter]!,
      (total, word) => _add(out, switch (operation) {
        .and => AndI64(total, word),
        .or => OrI64(total, word),
        .xor => XorI64(total, word),
        _ => AddI64(total, word),
      }),
    );
  }

  /// The address of an access that moves on by its own width each trip. All
  /// that no trip changes is added up before the loop.
  ValueId? _access(
    ValueId address,
    int offset,
    AccessWidth width, {
    required bool writes,
  }) {
    final sum = _loop.linear(address);
    if (sum == null || width != _width || sum.steps != width.bytes) {
      return null;
    }
    final place = sum.plus(_Linear(const {}, 0, offset));
    if (_vector == 0) _accesses.add((place: place, writes: writes));
    var base = _bases.where((b) => b.$1.plus(place, -1).isZero).firstOrNull?.$2;
    if (base == null) _bases.add((place, base = _sum(place, _ahead)));
    // A single access takes both parts of the address itself.
    ValueId moved() => _add(_trip, AddI64(base!, _counter));
    return _vectors == 1 ? moved() : _moved.putIfAbsent(base, moved);
  }

  /// The low part of each result needs only the low parts of its operands.
  ValueId? _compute(ComputeOp op) {
    ValueId? both(
      LaneArithmetic operation,
      ValueId left,
      ValueId right, {
      bool floating = false,
    }) {
      final l = _inLanes(left, floating: floating);
      final r = _inLanes(right, floating: floating);
      return l == null || r == null
          ? null
          : _add(_trip, BinaryLanes(operation, _width, l, r));
    }

    return switch (op) {
      ZeroExtendI32(:final value) ||
      SignExtendI32(:final value) when _width != .word => _lanes[value],
      AddI64(:final left, :final right) => both(.add, left, right),
      SubI64(:final left, :final right) => both(.subtract, left, right),
      AndI64(:final left, :final right) => both(.and, left, right),
      OrI64(:final left, :final right) => both(.or, left, right),
      XorI64(:final left, :final right) => both(.xor, left, right),
      BinaryF64(:final operation, :final left, :final right) => both(
        switch (operation) {
          .add => .addDouble,
          .subtract => .subtractDouble,
          .multiply => .multiplyDouble,
          .divide => .divideDouble,
        },
        left,
        right,
        floating: true,
      ),
      _ => null,
    };
  }

  ValueId? _inLanes(ValueId v, {bool floating = false}) {
    if (_lanes[v] case final lanes?) return lanes;
    if (_loop.linear(v)?.steps != 0) return null;
    return _repeated.putIfAbsent((v, floating), () {
      final word = _copy(v, _fixed, _ahead);
      return _add(_ahead, RepeatLane(word, _width, floating: floating));
    });
  }

  ValueId _add(List<(ValueId, WordOp)> out, WordOp op) {
    final id = _names.value();
    out.add((id, op));
    return id;
  }

  /// What [v], which no trip changes, is before the loop.
  ValueId _copy(
    ValueId v,
    Map<ValueId, ValueId> copies,
    List<(ValueId, WordOp)> out,
  ) {
    if (!_loop.isInside(v)) return v;
    if (copies[v] case final copy?) return copy;
    ValueId use(ValueId v) => _copy(v, copies, out);
    return copies[v] = _add(out, switch (_loop[v]!) {
      final ConstI64 number => number,
      AddI64(:final left, :final right) => AddI64(use(left), use(right)),
      SubI64(:final left, :final right) => SubI64(use(left), use(right)),
      MulI64(:final left, :final right) => MulI64(use(left), use(right)),
      ShiftLeftI64(:final left, :final right) => ShiftLeftI64(
        use(left),
        use(right),
      ),
      SubProductI64(:final from, :final left, :final right) => SubProductI64(
        use(from),
        use(left),
        use(right),
      ),
      EqualI64(:final left, :final right) => EqualI64(use(left), use(right)),
      SignedLessI64(:final left, :final right) => SignedLessI64(
        use(left),
        use(right),
      ),
      UnsignedLessI64(:final left, :final right) => UnsignedLessI64(
        use(left),
        use(right),
      ),
      final op => throw StateError('Not a sum: $op'),
    });
  }

  /// The way into the wide loop from [before], or past it into the other.
  List<BasicBlock<WordOp>> _enter(
    BasicBlock<WordOp> before,
    List<_Linear> distances,
  ) {
    final done = <BasicBlock<WordOp>>[];
    var id = before.id;
    var parameters = before.parameters;
    var out = [...before.definitions];
    final past = Edge(_names.block());
    void require(ValueId condition, bool holds) {
      final next = _names.block();
      final on = Edge(next);
      final end = holds
          ? Branch(condition, on, past)
          : Branch(condition, past, on);
      done.add(BasicBlock(id, parameters, out, end));
      (id, parameters, out) = (next, const [], []);
    }

    final count = 16 * _vectors ~/ _width.bytes;
    final start = _loop.entered[_loop.counter]!;
    final ValueId through;
    if (_loop[start] case ConstI64(:final bits)
        when bits >= 0 && bits < 1 << 62) {
      through = _add(out, ConstI64(bits + count));
    } else {
      // Neither this nor the sum is then negative.
      final high = _add(out, ShiftRightI64(start, 62));
      require(_add(out, EqualI64(high, _add(out, ConstI64(0)))), true);
      through = _add(out, AddI64(start, _add(out, ConstI64(count))));
    }
    final bounds = [for (final v in _loop.limits) _copy(v, {}, out)];
    final limit = bounds.reduce(
      (a, b) => _add(out, SelectI64(_add(out, SignedLessI64(b, a)), b, a)),
    );
    require(_add(out, SignedLessI64(through, limit)), true);
    for (final (condition, holds) in _loop.conditions) {
      require(_copy(condition, {}, out), holds);
    }
    for (final distance in distances) {
      final near = _sum(distance.plus(_Linear(const {}, 0, -1)), out);
      final reach = _add(out, ConstI64(16 * _vectors - 1));
      require(_add(out, UnsignedLessI64(near, reach)), false);
    }
    final last = _add(out, AddI64(limit, _add(out, ConstI64(-count))));
    out.addAll(_ahead);
    // Each trip below the limit has memory of its own, so this cannot wrap.
    final shift = _width.bytes.bitLength - 1;
    ValueId inBytes(ValueId trips) => shift == 0
        ? trips
        : _add(out, ShiftLeftI64(trips, _add(out, ConstI64(shift))));
    final end = inBytes(last);
    final first = switch (_loop[start]) {
      ConstI64(:final bits) => _add(out, ConstI64(bits << shift)),
      _ => inBytes(start),
    };
    final trips = _names.block();
    final entry = Edge(trips, [first, for (final p in _parts) p.first]);
    done
      ..add(BasicBlock(id, parameters, out, Jump(entry)))
      ..addAll(_trips(trips, end, shift))
      ..add(BasicBlock(past.block, const [], const [], Jump(_loop.entry)));
    return done;
  }

  List<_Part> get _parts => [for (final parts in _sums.values) ...parts];

  /// The wide loop, whose counter stops at [end], and the way from it into the
  /// one that was there.
  List<BasicBlock<WordOp>> _trips(BlockId trips, ValueId end, int shift) {
    final step = _add(_trip, ConstI64(16 * _vectors));
    final next = _add(_trip, AddI64(_counter, step));
    final more = _add(_trip, SignedLessI64(next, end)), rest = _names.block();
    final out = <(ValueId, WordOp)>[];
    final reached = {
      _loop.counter: shift == 0 ? next : _add(out, ShiftRightI64(next, shift)),
      for (final sum in _loop.sums) sum.parameter: _total(sum, out),
    };
    final again = Edge(trips, [next, for (final p in _parts) p.next]);
    final on = [for (final p in _loop.header.parameters) reached[p]!];
    return [
      BasicBlock(
        trips,
        [_counter, for (final p in _parts) p.part],
        _trip,
        Branch(more, again, Edge(rest)),
      ),
      BasicBlock(rest, const [], out, Jump(Edge(_loop.header.id, on))),
    ];
  }

  /// [place] apart from what the counter adds.
  ValueId _sum(_Linear place, List<(ValueId, WordOp)> out) {
    final terms = place.terms.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    ValueId? sum;
    for (final MapEntry(key: v, value: n) in terms) {
      final left = sum;
      if (n == -1 && left != null) {
        sum = _add(out, SubI64(left, v));
        continue;
      }
      final part = n == 1 ? v : _add(out, MulI64(v, _add(out, ConstI64(n))));
      sum = left == null ? part : _add(out, AddI64(left, part));
    }
    if (sum != null && place.number == 0) return sum;
    final number = _add(out, ConstI64(place.number));
    return sum == null ? number : _add(out, AddI64(sum, number));
  }
}
