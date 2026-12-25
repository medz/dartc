import 'dart:typed_data';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_runtime/dartc_runtime.dart'
    show divideTrips, jobRecord, rangeRecord;

import 'unused.dart';

part 'counted_loop.dart';
part 'divided_loops.dart';
part 'lane_folds.dart';
part 'lane_choices.dart';
part 'lane_shifts.dart';
part 'single_lanes.dart';

/// Which numbers a processor can order in lanes besides those with a sign that
/// are narrower than a word.
typedef LaneOrders = ({bool words, bool unsigned});

/// Runs the trips of loops over elements several at a time where nothing can
/// tell. A loop with steps of sixteen bytes, or of several times that where a
/// step of a sum waits for the last or the counter takes as long as the lanes,
/// goes before the one there is, which still does what is left. It runs only
/// while every test of the trips it takes together holds, and the loop that was
/// there tests the next one, so each failure comes from that, with all that the
/// trips before it wrote.
LirFunction widenLoops(
  LirFunction function, {
  required LaneOrders orders,
  LoopDivision? division,
}) {
  if (function.signature.changes != null) return function;
  final loops = function.dominators.loops;
  if (loops.isEmpty) return function;
  final names = _Names(function.valueLimit, function.blockLimit);
  final wide = [
    for (final MapEntry(key: header, value: body) in loops.entries)
      if (!body.any((b) => b != header && loops.containsKey(b)))
        ?_Loop.at(function, header, body, names),
  ];
  if (wide.isEmpty) return function;
  final ways = <BlockId, List<BasicBlock<WordOp>>>{};
  final landings = <BlockId, _Landing>{};
  for (final loop in wide) {
    final way = _Widening(loop, names, orders, division).build();
    if (way == null) continue;
    ways[loop.before.id] = way;
    if (loop.landing case final landing?) landings[loop.header.id] = landing;
  }
  // The end of a trip can pass on a word that nothing reads, which no lanes do.
  return LirFunction(
    function.declaration,
    withoutUnused([
      for (final b in function.blocks) ...[
        ...?ways[landings[b.id]?.block],
        ...ways[b.id] ?? [if (landings.isEmpty) b else _landing(b, landings)],
      ],
    ]),
    signature: function.signature,
  );
}

/// [b] with its ways into loops from outside leading to what is before these.
BasicBlock<WordOp> _landing(
  BasicBlock<WordOp> b,
  Map<BlockId, _Landing> landings,
) => b.changed(
  end: b.end.mapEdges(
    (edge) => switch (landings[edge.block]) {
      final landing? when !landing.inside.contains(b.id) => Edge(
        landing.block,
        [for (final i in landing.differ) edge.arguments[i]],
      ),
      _ => edge,
    },
  ),
);

/// Eight times a number of so many bits is a number with a sign.
const _mostBits = 59;

final class _Names(var int _value, var int _block) {
  ValueId value() => ValueId(_value++);
  BlockId block() => BlockId(_block++);
}

/// Where a trip reads or writes one element.
typedef _Access = ({_Linear place, bool writes});

/// One part of a sum: what it starts from, the parameter that carries it and
/// what a trip makes of that.
final class _Part(
  final ValueId part, {
  required final ValueId first,
  required final ValueId next,
});

/// The least and the greatest number that a word can be.
typedef _Range = (int, int);

/// Lanes with the low parts of words, between which numbers all of these are if
/// that is known. They can be the same in each trip, so that the loop has them
/// from before it, and then may repeat the word `fixed`.
final class _Lanes(
  final ValueId id,
  final _Range? range, {
  final bool isAhead = false,
  final ValueId? fixed,
});

/// The loop that takes several trips of [_loop] together.
final class _Widening(
  final _Loop _loop,
  final _Names _names,
  final LaneOrders _orders,
  final LoopDivision? _division,
) {
  /// What the loop reads that no trip changes, and what each trip does.
  final _ahead = <(ValueId, WordOp)>[], _trip = <(ValueId, WordOp)>[];

  /// Where each access begins before the loop.
  final _bases = <(_Linear, ValueId)>[];
  final _moved = <ValueId, ValueId>{};
  final _repeated = <(ValueId, bool), _Lanes>{};
  final _numbers = <int, _Lanes>{};
  final _lanes = <ValueId, _Lanes>{};

  /// Lanes that are to be shifted left by a number of bits.
  final _raised = <ValueId, (_Lanes, int)>{};

  /// Words that are doubles as four singles, or as two pairs of doubles.
  final _singles = <ValueId, _Lanes?>{};
  final _doubles = <ValueId, _Doubles?>{};
  final _repeatedDoubles = <ValueId, ValueId>{};

  /// Comparisons that differ between lanes.
  final _masks = <ValueId, _Mask>{};

  /// Words that have to be numbers of an element, and whether it has a sign.
  final _within = <(ValueId, bool)>{};
  final _turned = <ValueId, ValueId>{};
  final _accesses = <_Access>[];
  late final AccessWidth _width;

  /// How many times sixteen bytes a trip takes, and which of these come next.
  /// A processor can start four additions before the first one is done, which
  /// a single sum has to wait for. A sum of narrow elements needs two lanes for
  /// each of them or more, but a count fits in the lanes of a trip.
  late final _vectors = switch (_loop.sums.length) {
    1 when _loop.sums.every(_staysInLanes) => 4,
    2 when _loop.sums.every(_staysInLanes) => 2,
    1 => 2,
    0 when _isShort => 2,
    _ => 1,
  };
  var _vector = 0;

  /// Whether the counter and the jump of a trip take as much as its lanes do.
  /// A processor starts about eight operations in a cycle and one trip.
  bool get _isShort {
    final tested = {for (final (condition, _) in _loop.tests) condition};
    final work = _loop.definitions.where(
      (d) => !tested.contains(d.$1) && _loop.linear(d.$1) == null,
    );
    return work.length <= 5;
  }

  final _sums = <_Sum, List<_Part>>{};

  /// What the vectors of a trip add to a word.
  final _added = <_Sum, List<_Lanes>>{};
  final _ways = <ValueId, _Lanes>{};

  /// Whether the numbers of a fold have a sign in their lanes.
  final _signs = <_Sum, bool>{};

  /// How many bytes an access moves on where the counter goes up by one.
  late final _unit = _width.bytes ~/ _loop.step;

  /// The bytes that each access has moved on by.
  late final _counter = _names.value();

  /// What goes in the place of the block before the loop, or null if one trip
  /// has to follow the other.
  List<BasicBlock<WordOp>>? build() {
    final definitions = _loop.definitions;
    final ops = definitions.map((d) => d.$2);
    final width =
        ops.whereType<StoreWord>().firstOrNull?.width ??
        ops.whereType<LoadWord>().firstOrNull?.width;
    if (width == null) return null;
    if (_loop.sums.isEmpty && !ops.any((op) => op is StoreWord)) return null;
    if (width.bytes % _loop.step != 0 || !_begins) return null;
    _width = width;
    for (; _vector < _vectors; _vector++) {
      for (final known in [
        _lanes,
        _raised,
        _masks,
        _ways,
        _singles,
        _doubles,
      ]) {
        known.clear();
      }
      if (!definitions.every((d) => _step(d.$1, d.$2))) return null;
    }
    _added.forEach(_addAcross);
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

  /// Whether what is known before the loop allows it to begin.
  bool get _begins => [
    _loop.start,
    for (final sum in _loop.starts) sum.at(_loop.start),
    for (final (:from, steps: _, :limit) in _loop.limits)
      if (!from.isZero) _loop.linear(limit)!,
  ].every((first) => !first.isNumber || first.number >> _mostBits == 0);

  /// Whether a trip can reach what the first of two accesses that far apart
  /// does in a later one of the same lanes. Those of the next sixteen bytes
  /// come after all of these.
  bool _overlaps(int distance) => distance > 0 && distance < 16;

  bool _step(ValueId id, WordOp op) {
    for (final sum in _loop.sums) {
      if (sum.nodes.contains(id)) return id != sum.next || _accumulate(sum);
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
        _add(_trip, StoreLanes(at, lanes.id, 16 * _vector));
        return true;
      case ComputeOp():
        // What reads a word that has no lanes finds none.
        _follow(id, op);
        return true;
      default:
        return false;
    }
  }

  void _follow(ValueId id, ComputeOp op) {
    switch (op) {
      case ShiftLeftI64(:final left, :final right)
          when _loop[right] is ConstI64:
        _shiftLeft(id, left, (_loop[right]! as ConstI64).bits);
      case final ShiftRightI64 op:
        _shiftRight(id, op);
      case RotateRightI32(:final value, :final bits) when _width == .word32:
        if (_lanes[value] case final lanes?) _lanes[id] = _rotated(lanes, bits);
      case ConvertFloat(:final value, narrow: true) when _width == .word32:
        if (_rounded(value) case final lanes?) _lanes[id] = lanes;
      case SwapBytesI64(:final value, :final width) when width == _width:
        if (_lanes[value] case final lanes?) {
          final swapped = _add(_trip, SwapLanes(lanes.id, width));
          final range = width == .word ? null : _numbersOf(signed: false);
          _lanes[id] = _inTrip(swapped, range);
        }
      case Comparison():
        if (_compare(op) case final mask?) _masks[id] = mask;
      case CopyI64(:final value) when _masks.containsKey(value):
        _masks[id] = _masks[value]!;
      default:
        if (op.inputs.any(
          (v) => _lanes.containsKey(v) || _masks.containsKey(v),
        )) {
          if (_compute(op) case final lanes?) _lanes[id] = lanes;
        }
    }
  }

  /// All numbers that a lane can be.
  _Range _numbersOf({required bool signed}) {
    final bits = 8 * _width.bytes, half = 1 << bits - 1;
    return signed ? (-half, half - 1) : (0, (1 << bits) - 1);
  }

  _Lanes _inTrip(ValueId id, [_Range? range]) => _Lanes(id, range);

  bool _load(ValueId id, ValueId address, int offset, AccessWidth width) {
    final at = _access(address, offset, width, writes: false);
    if (at == null) return false;
    final lanes = _add(_trip, LoadLanes(at, 16 * _vector));
    final range = _width == .word ? null : _numbersOf(signed: false);
    _lanes[id] = _inTrip(lanes, range);
    return true;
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
    if (sum == null || width != _width || sum.steps != _unit) {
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
  _Lanes? _compute(ComputeOp op) => switch (op) {
    CopyI64(:final value) => _lanes[value],
    ZeroExtendI32(:final value) || SignExtendI32(:final value)
        when _width != .word =>
      _extend(_lanes[value]!, signed: op is SignExtendI32),
    SelectI64(:final condition, :final ifTrue, :final ifFalse) => _choose(
      _masks[condition],
      (floating) => _inLanes(ifTrue, floating: floating),
      (floating) => _inLanes(ifFalse, floating: floating),
    ),
    AddI64(:final left, :final right) => _both(.add, left, right),
    SubI64(:final left, :final right) => _both(.subtract, left, right),
    MulI64(:final left, :final right)
        when _width == .half || _width == .word32 =>
      _both(.multiply, left, right),
    AndI64(:final left, :final right) =>
      switch (_loop[right]) {
            ConstI64(:final bits) => _masked(left, bits),
            _ => null,
          } ??
          _both(.and, left, right),
    OrI64(:final left, :final right) => _both(.or, left, right),
    XorI64(:final left, :final right) => _both(.xor, left, right),
    SqrtF64(:final value) when _width == .word => _inTrip(
      _add(_trip, RootLanes(_lanes[value]!.id, .word)),
    ),
    BinaryF64(:final operation, :final left, :final right) => _both(
      operation.lanes,
      left,
      right,
      floating: true,
    ),
    _ => null,
  };

  _Lanes? _both(
    LaneArithmetic operation,
    ValueId left,
    ValueId right, {
    bool floating = false,
  }) {
    final l = _inLanes(left, floating: floating);
    final r = _inLanes(right, floating: floating);
    return l == null || r == null ? null : _combine(_trip, operation, l, r);
  }

  _Lanes _combine(
    List<(ValueId, WordOp)> out,
    LaneArithmetic operation,
    _Lanes left,
    _Lanes right,
  ) => _inTrip(
    _add(out, BinaryLanes(operation, _width, left.id, right.id)),
    switch ((operation, left.range, right.range)) {
      (.add, final a, final b) => _plus(a, b),
      (.subtract, final a, (final c, final d)) => _plus(a, (-d, -c)),
      (.multiply, final a, final b) => _times(a, b),
      (.and, _, (>= 0, final most)) ||
      (.and, (>= 0, final most), _) => (0, most),
      _ => null,
    },
  );

  /// Words narrower than 32 bits stay what they are.
  _Lanes _extend(_Lanes lanes, {required bool signed}) {
    final half = 1 << 31;
    final (least, most) = signed ? (-half, half - 1) : (0, 2 * half - 1);
    final stays = switch (lanes.range) {
      (final a, final b) => least <= a && b <= most,
      null => false,
    };
    if (stays) return lanes;
    return _inTrip(lanes.id, _width == .word32 ? (least, most) : null);
  }

  _Lanes? _inLanes(ValueId v, {bool floating = false}) {
    if (_lanes[v] case final lanes?) return lanes;
    if (_loop.linear(v)?.steps != 0) return null;
    return _repeated.putIfAbsent((v, floating), () {
      final word = _sum(_loop.linear(v)!, _ahead);
      return _Lanes(
        _add(_ahead, RepeatLane(word, _width, floating: floating)),
        switch (_loop[v]) {
          ConstI64(:final bits) => (bits, bits),
          _ => null,
        },
        isAhead: true,
        fixed: v,
      );
    });
  }

  /// A number in all lanes.
  _Lanes _number(int n) => _numbers[n] ??= _Lanes(
    _add(_ahead, RepeatLane(_add(_ahead, ConstI64(n)), _width)),
    (n, n),
    isAhead: true,
  );

  ValueId _add(List<(ValueId, WordOp)> out, WordOp op) {
    final id = _names.value();
    out.add((id, op));
    return id;
  }

  /// What [condition], a comparison that no trip changes, is before the loop.
  ValueId _test(ValueId condition, List<(ValueId, WordOp)> out) {
    if (!_loop.isInside(condition)) return condition;
    ValueId use(ValueId v) => _test(v, out);
    return _add(out, switch (_loop[condition]!) {
      final ConstI64 number => number,
      EqualI64(:final left, :final right) => EqualI64(use(left), use(right)),
      SignedLessI64(:final left, :final right) => SignedLessI64(
        use(left),
        use(right),
      ),
      UnsignedLessI64(:final left, :final right) => UnsignedLessI64(
        use(left),
        use(right),
      ),
      final op => throw StateError('No test of a trip: $op'),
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

    // What the last trip that a step takes together tests beyond the first.
    final reach = 16 * _vectors ~/ _unit - _loop.step + _loop.ahead;
    final start = _loop.entered[_loop.counter]!;
    final low = [
      if (_loop.start case _Linear(isNumber: false)) start,
      for (final sum in _loop.starts)
        if (sum.at(_loop.start) case final first when !first.isNumber)
          _sum(first, out),
      for (final (:from, steps: _, :limit) in _loop.limits)
        if (_loop.linear(limit)! case final most
            when !from.isZero && !most.isNumber)
          _sum(most, out),
    ];
    if (low.isNotEmpty) {
      // None of these is negative, and no sum of them wraps.
      final any = low.reduce((a, b) => _add(out, OrI64(a, b)));
      final high = _add(out, ShiftRightI64(any, _mostBits));
      require(_add(out, EqualI64(high, _add(out, ConstI64(0)))), true);
    }
    final through = _loop.start.isNumber
        ? _add(out, ConstI64(_loop.start.number + reach))
        : _add(out, AddI64(start, _add(out, ConstI64(reach))));
    final bounds = [
      for (final (:from, :steps, :limit) in _loop.limits)
        if (_sum(_loop.linear(limit)!.plus(from, -1), out) case final bound)
          steps == 1
              ? bound
              : _add(
                  out,
                  ShiftRightI64(bound, steps.bitLength - 1, signed: true),
                ),
    ];
    final limit = bounds.reduce(
      (a, b) => _add(out, SelectI64(_add(out, SignedLessI64(b, a)), b, a)),
    );
    require(_add(out, SignedLessI64(through, limit)), true);
    for (final (condition, holds) in _loop.conditions) {
      require(_test(condition, out), holds);
    }
    for (final (word, signed) in _within) {
      final (least, _) = _numbersOf(signed: signed);
      final from = _add(out, ConstI64(-least));
      final number = _add(out, AddI64(_sum(_loop.linear(word)!, out), from));
      final all = _add(out, ConstI64(1 << 8 * _width.bytes));
      require(_add(out, UnsignedLessI64(number, all)), true);
    }
    for (final distance in distances) {
      final near = _sum(distance.plus(_Linear(const {}, 0, -1)), out);
      final most = _add(out, ConstI64(15));
      require(_add(out, UnsignedLessI64(near, most)), false);
    }
    final last = _add(out, AddI64(limit, _add(out, ConstI64(-reach))));
    out.addAll(_ahead);
    final shift = _unit.bitLength - 1, trips = _names.block();
    final course = _course(trips, start, last, shift, out);
    final (way, shared) = switch (_division) {
      final division? when _divides => _divide(
        division,
        out,
        course,
        distances,
        shift,
      ),
      _ => (Jump(course.entry), const <BasicBlock<WordOp>>[]),
    };
    done
      ..add(BasicBlock(id, parameters, out, way))
      ..addAll(shared)
      ..addAll(_trips(trips, course.end, shift))
      ..add(BasicBlock(past.block, const [], const [], Jump(_loop.entry)));
    return done;
  }

  /// The way into [trips] from the trip [start] to before [last], which count
  /// bytes. Each trip below the limit has memory of its own, so this cannot
  /// wrap.
  _Course _course(
    BlockId trips,
    ValueId start,
    ValueId last,
    int shift,
    List<(ValueId, WordOp)> out,
  ) {
    ValueId inBytes(ValueId trips) => shift == 0
        ? trips
        : _add(out, ShiftLeftI64(trips, _add(out, ConstI64(shift))));
    final end = inBytes(last);
    final first = switch (_loop[start]) {
      ConstI64(:final bits) => _add(out, ConstI64(bits << shift)),
      _ => inBytes(start),
    };
    final entry = Edge(trips, [first, for (final p in _parts) p.first]);
    return (first: first, end: end, entry: entry);
  }

  List<_Part> get _parts => [for (final parts in _sums.values) ...parts];

  /// The wide loop, whose counter stops at [end], and the way from it into the
  /// one that was there.
  List<BasicBlock<WordOp>> _trips(BlockId trips, ValueId end, int shift) {
    final rest = _names.block(), round = _round(trips, _trip, end, Edge(rest));
    final next = round.end.edges.first.arguments.first;
    final out = <(ValueId, WordOp)>[];
    final count = shift == 0 ? next : _add(out, ShiftRightI64(next, shift));
    final reached = {
      ..._counted(count, out),
      for (final sum in _loop.sums)
        sum.parameter: _total(sum, _loop.entered[sum.parameter]!, out),
    };
    return [round, BasicBlock(rest, const [], out, Jump(_goOn(reached)))];
  }

  /// The block [id] that does [trip] until the counter reaches [end].
  BasicBlock<WordOp> _round(
    BlockId id,
    List<(ValueId, WordOp)> trip,
    ValueId end,
    Edge rest,
  ) {
    final step = _add(trip, ConstI64(16 * _vectors));
    final next = _add(trip, AddI64(_counter, step));
    final more = _add(trip, SignedLessI64(next, end));
    final again = Edge(id, [next, for (final p in _parts) p.next]);
    return BasicBlock(
      id,
      [_counter, for (final p in _parts) p.part],
      trip,
      Branch(more, again, rest),
    );
  }

  /// What each parameter that moves on by a number is where the counter is
  /// [count].
  Map<ValueId, ValueId> _counted(ValueId count, List<(ValueId, WordOp)> out) =>
      {
        for (final MapEntry(key: p, value: sum) in _loop.counters.entries)
          p: p == _loop.counter
              ? count
              : _sum(sum.at(_Linear({count: 1}, 0, 0)), out),
      };

  /// The way into the loop that was there with what each parameter has reached.
  Edge _goOn(Map<ValueId, ValueId> reached) => Edge(_loop.header.id, [
    for (final p in _loop.header.parameters) reached[p]!,
  ]);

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
