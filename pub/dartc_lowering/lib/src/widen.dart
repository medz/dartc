import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';

/// Runs the trips of loops over elements several at a time where nothing can
/// tell. A loop with sixteen byte steps goes before the one there is, which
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
  var blocks = function.blocks;
  final names = _Names(function.valueLimit, function.blockLimit);
  for (final loop in wide) {
    blocks = _Widening(loop, names).apply(blocks) ?? blocks;
  }
  return LirFunction(
    function.declaration,
    blocks,
    signature: function.signature,
  );
}

final class _Names(var int _value, var int _block) {
  ValueId value() => ValueId(_value++);
  BlockId block() => BlockId(_block++);
}

/// A sum of values from outside a loop, a multiple of its counter and a
/// number.
final class _Linear(
  final Map<ValueId, int> terms,
  final int steps,
  final int number,
) {
  _Linear plus(_Linear other, [int factor = 1]) => _Linear(
    {
      for (final v in {...terms.keys, ...other.terms.keys})
        if ((terms[v] ?? 0) + factor * (other.terms[v] ?? 0) case final n
            when n != 0)
          v: n,
    },
    steps + factor * other.steps,
    number + factor * other.number,
  );

  bool get isNumber => terms.isEmpty && steps == 0;
  bool get isZero => isNumber && number == 0;
}

/// Where a trip reads or writes one element.
typedef _Access = ({_Linear place, bool writes});

/// A loop whose trips all take the same way through its [body] and count one
/// up, and what every trip tests.
final class _Loop._(
  final BlockId before,
  final Edge entry,
  final BasicBlock<WordOp> header,
  final List<BasicBlock<WordOp>> body,
  final ValueTable<WordOp> _ops,
) {
  /// What the loop defines.
  final _homes = <ValueId>{};
  final _linear = <ValueId, _Linear?>{};
  late final ValueId counter;

  /// What the counter has to be below, and other conditions with whether
  /// they have to hold.
  final limits = <ValueId>{};
  final conditions = <(ValueId, bool)>[];

  static _Loop? at(LirFunction f, BlockId id, Set<BlockId> inside) {
    final blocks = f.blockTable;
    final entries = [
      for (final b in f.blocks)
        if (!inside.contains(b.id))
          for (final e in b.end.edges)
            if (e.block == id) (b, e),
    ];
    if (entries.length != 1 || entries.single.$1.end is! Jump) return null;
    final way = <BasicBlock<WordOp>>[];
    Edge? next = Edge(id);
    do {
      final b = blocks[next!.block]!;
      if (way.contains(b) || way.isNotEmpty && b.parameters.isNotEmpty) {
        return null;
      }
      way.add(b);
      next = b.end.edges.where((e) => inside.contains(e.block)).singleOrNull;
      if (next == null) return null;
    } while (next.block != id);
    if (way.length != inside.length) return null;
    final (before, entry) = entries.single;
    final loop = _Loop._(before.id, entry, blocks[id]!, way, f.operations);
    return loop._counts(next.arguments) && loop._tests() ? loop : null;
  }

  bool _counts(List<ValueId> back) {
    for (final b in body) {
      _homes
        ..addAll(b.parameters)
        ..addAll(b.definitions.map((d) => d.$1));
    }
    if (header.parameters.length != 1) return false;
    counter = header.parameters.single;
    final step = linear(back.single);
    return step != null &&
        step.terms.isEmpty &&
        step.steps == 1 &&
        step.number == 1;
  }

  bool _tests() {
    for (final b in body) {
      final end = b.end;
      if (end is Jump) continue;
      if (end is! Branch) return false;
      final holds = !_leaves(end.yes);
      final condition = _ops[end.condition];
      if (_isFixed(end.condition)) {
        conditions.add((end.condition, holds));
        continue;
      }
      if (condition is! CompareI64) return false;
      final CompareI64(:left, :right) = condition;
      if (_isFixed(left) && _isFixed(right)) {
        conditions.add((end.condition, holds));
        continue;
      }
      final index = linear(left);
      if (condition is EqualI64 ||
          !holds ||
          !_isFixed(right) ||
          index == null ||
          index.terms.isNotEmpty ||
          index.steps != 1 ||
          index.number < 0 ||
          index.number > 1) {
        return false;
      }
      limits.add(right);
    }
    return limits.isNotEmpty;
  }

  bool _leaves(Edge edge) => !body.any((b) => b.id == edge.block);

  /// Whether [v] is a number or from outside the loop.
  bool _isFixed(ValueId v) => !_homes.contains(v) || _ops[v] is ConstI64;

  WordOp? operator [](ValueId v) => _ops[v];

  bool isInside(ValueId v) => _homes.contains(v);

  /// How [v] follows from the counter, or null if it does not by sums alone.
  _Linear? linear(ValueId v) => _linear.putIfAbsent(v, () {
    if (v == counter) return _Linear(const {}, 1, 0);
    if (!_isFixed(v) || _ops[v] is ConstI64) return _inLoop(v);
    return _Linear({v: 1}, 0, 0);
  });

  _Linear? _inLoop(ValueId v) {
    switch (_ops[v]) {
      case ConstI64(:final bits):
        return _Linear(const {}, 0, bits);
      case AddI64(:final left, :final right):
        return _sum(left, right, 1);
      case SubI64(:final left, :final right):
        return _sum(left, right, -1);
      case MulI64(:final left, :final right) when _number(right) != null:
        return _sum(null, left, _number(right)!);
      case ShiftLeftI64(:final left, :final right) when _number(right) != null:
        return _sum(null, left, 1 << (_number(right)! & 63));
      case SubProductI64(:final from, :final left, :final right)
          when _number(right) != null:
        return _sum(from, left, -_number(right)!);
      default:
        return null;
    }
  }

  int? _number(ValueId v) => switch (_ops[v]) {
    ConstI64(:final bits) => bits,
    _ => null,
  };

  _Linear? _sum(ValueId? base, ValueId other, int factor) {
    final from = base == null ? _Linear(const {}, 0, 0) : linear(base);
    final by = linear(other);
    return from == null || by == null ? null : from.plus(by, factor);
  }
}

/// The loop that takes several trips of [_loop] together.
final class _Widening(final _Loop _loop, final _Names _names) {
  /// What the loop reads that no trip changes, and what each trip does.
  final _ahead = <(ValueId, WordOp)>[], _trip = <(ValueId, WordOp)>[];
  final _fixed = <ValueId, ValueId>{};

  /// Where each access begins before the loop.
  final _bases = <(_Linear, ValueId)>[];
  final _repeated = <(ValueId, bool), ValueId>{};
  final _lanes = <ValueId, ValueId>{};

  /// Lanes that are to be shifted left by a number of bits.
  final _raised = <ValueId, (ValueId, int)>{};
  final _accesses = <_Access>[];
  late final AccessWidth _width;

  /// The bytes that each access has moved on by.
  late final _counter = _names.value();

  List<BasicBlock<WordOp>>? apply(List<BasicBlock<WordOp>> blocks) {
    final definitions = _loop.body.expand((b) => b.definitions);
    final store = definitions.map((d) => d.$2).whereType<StoreWord>();
    if (store.isEmpty) return null;
    _width = store.first.width;
    if (!definitions.every((d) => _step(d.$1, d.$2))) return null;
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
    return [
      for (final b in blocks)
        if (b.id == _loop.before) ..._enter(b, distances) else b,
    ];
  }

  /// Whether a trip can reach what the first of two accesses that far apart
  /// does in a later one of the same sixteen bytes.
  static bool _overlaps(int distance) => distance > 0 && distance < 16;

  bool _step(ValueId id, WordOp op) {
    switch (op) {
      case RetainReference(:final value):
        _add(_trip, RetainReference(value));
        return !_loop.isInside(value);
      case LoadWord(:final address, :final width, :final offset):
        return _load(id, address, offset, width);
      case LoadF64(:final address, :final offset):
        return _load(id, address, offset, .word);
      case StoreWord(:final address, :final value, :final width, :final offset):
        final lanes = _inLanes(value);
        final at = _access(address, offset, width, writes: true);
        if (lanes == null || at == null) return false;
        _add(_trip, StoreLanes(at, lanes));
        return true;
      case ShiftLeftI64(:final left, :final right)
          when _lanes.containsKey(left) && _loop[right] is ConstI64:
        _raised[id] = (_lanes[left]!, (_loop[right]! as ConstI64).bits);
        return true;
      case ShiftRightI64(:final value, :final bits)
          when _raised.containsKey(value):
        final (lanes, by) = _raised[value]!;
        _lanes[id] = lanes;
        // Both keep the low part of the word and only extend it.
        return by == bits && 64 - bits >= 8 * _width.bytes;
      case ComputeOp() when op.inputs.any(_lanes.containsKey):
        final made = _compute(op);
        if (made == null) return false;
        _lanes[id] = made;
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
    _lanes[id] = _add(_trip, LoadLanes(at));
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
    if (sum == null || width != _width || sum.steps != width.bytes) {
      return null;
    }
    final place = sum.plus(_Linear(const {}, 0, offset));
    _accesses.add((place: place, writes: writes));
    var base = _bases.where((b) => b.$1.plus(place, -1).isZero).firstOrNull?.$2;
    if (base == null) _bases.add((place, base = _sum(place, _ahead)));
    return _add(_trip, AddI64(base, _counter));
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

    final count = 16 ~/ _width.bytes;
    final start = _loop.entry.arguments.single;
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
      require(_add(out, UnsignedLessI64(near, _add(out, ConstI64(15)))), false);
    }
    final trips = _names.block();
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
    done.add(BasicBlock(id, parameters, out, Jump(Edge(trips, [first]))));
    final next = _add(_trip, AddI64(_counter, _add(_trip, ConstI64(16))));
    final more = _add(_trip, SignedLessI64(next, end)), rest = _names.block();
    done.add(
      BasicBlock(
        trips,
        [_counter],
        _trip,
        Branch(more, Edge(trips, [next]), Edge(rest)),
      ),
    );
    out = [];
    final taken = shift == 0 ? next : _add(out, ShiftRightI64(next, shift));
    done.add(
      BasicBlock(rest, const [], out, Jump(Edge(_loop.header.id, [taken]))),
    );
    done.add(BasicBlock(past.block, const [], const [], Jump(_loop.entry)));
    return done;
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
