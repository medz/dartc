part of 'widen.dart';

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

  /// What this is where the counter is [start].
  _Linear at(_Linear start) => _Linear(terms, 0, number).plus(start, steps);

  bool get isNumber => terms.isEmpty && steps == 0;
  bool get isCounter => terms.isEmpty && steps == 1 && number == 0;
  bool get isZero => isNumber && number == 0;
}

/// What a counter can go up by, and how many times it something else can.
const _steady = [1, 2, 4, 8];

/// A new block before a loop, which takes the parameters of the loop that are
/// not the same on all ways into it from outside.
typedef _Landing = ({BlockId block, List<int> differ, Set<BlockId> inside});

/// `steps` times a counter and `from`, which has to be below `limit`.
typedef _Limit = ({_Linear from, int steps, ValueId limit});

/// A loop whose trips all do the same and count up, and what every trip
/// tests. A branch that only chooses between values is a choice of these.
final class _Loop._(
  final BasicBlock<WordOp> before,
  final Edge entry,
  final BasicBlock<WordOp> header,
  final _Trip _trip,
  final ValueTable<WordOp> _ops,

  /// What [before] is if the function has no such block.
  final _Landing? landing,
) {
  /// What the loop defines.
  final _homes = <ValueId>{};
  final _linear = <ValueId, _Linear?>{};
  late final ValueId counter;

  /// What the counter is before the first trip.
  late final _Linear start;

  /// What a trip adds to the counter: a power of two up to eight.
  late final int step;

  /// What each parameter that moves on by a number is.
  final counters = <ValueId, _Linear>{};

  /// What multiples of the counter with more added have to be below, and other
  /// conditions with whether they have to hold.
  final limits = <_Limit>[];

  /// Other multiples with more added that have to begin at zero or above.
  final starts = <_Linear>[];
  final conditions = <(ValueId, bool)>[];

  /// How much more than the counter a trip tests at most. From a step on, it
  /// asks whether there is another trip, which then can begin. Otherwise that
  /// finds out itself.
  var ahead = 0;
  final sums = <_Sum>[];

  /// What each trip does.
  List<(ValueId, WordOp)> get definitions => _trip.definitions;
  List<(ValueId, bool)> get tests => _trip.tests;
  late final _inside = {for (final (id, op) in definitions) id: op};
  List<ValueId> get _back => _trip.back!.arguments;

  /// What each parameter is before the first trip.
  late final entered = Map.fromIterables(header.parameters, entry.arguments);

  static _Loop? at(
    LirFunction f,
    BlockId id,
    Set<BlockId> inside,
    _Names names,
  ) {
    final blocks = f.blockTable, header = blocks[id]!;
    final trip = _Trip(blocks, f.incoming, inside);
    if (!trip.follow(header)) return null;
    final entries = f.incoming[id]!.where((b) => !inside.contains(b.id));
    var before = entries.singleOrNull;
    _Landing? landing;
    if (before == null || before.end is! Jump) {
      if (entries.isEmpty || entries.any((b) => b.end is Catch)) return null;
      final ways = [
        for (final b in entries)
          for (final edge in b.end.edges)
            if (edge.block == id) edge.arguments,
      ];
      final first = ways.first;
      final differ = [
        for (final (i, v) in first.indexed)
          if (ways.any((way) => way[i] != v)) i,
      ];
      final given = {for (final i in differ) i: names.value()};
      before = BasicBlock(
        names.block(),
        given.values,
        const [],
        Jump(Edge(id, [for (final (i, v) in first.indexed) given[i] ?? v])),
      );
      landing = (block: before.id, differ: differ, inside: inside);
    }
    final entry = before.end.edges.single;
    final loop = _Loop._(before, entry, header, trip, f.operations, landing);
    return loop._steps() && loop._tests() ? loop : null;
  }

  bool _steps() {
    _homes.addAll(_inside.keys);
    // What a trip begins with is fixed until it is known how that moves on.
    final steps = <ValueId, int>{};
    for (final (i, p) in header.parameters.indexed) {
      final moved = linear(_back[i])?.plus(_Linear({p: 1}, 0, 0), -1);
      if (moved != null && moved.isNumber) steps[p] = moved.number;
    }
    _linear.clear();
    _homes.addAll(header.parameters);
    for (final (i, p) in header.parameters.indexed) {
      if (_sumOf(p, _back[i]) case final sum?) {
        sums.add(sum);
        steps.remove(p);
      } else if (!steps.containsKey(p)) {
        return false;
      }
    }
    if (steps.isEmpty) return false;
    final least = steps.values.reduce((a, b) => a < b ? a : b);
    if (!_steady.contains(least)) return false;
    step = least;
    counter = steps.keys.firstWhere((p) => steps[p] == least);
    start = _startOf(counter);
    for (final MapEntry(key: p, value: n) in steps.entries) {
      if (n % step != 0) return false;
      final times = n ~/ step;
      counters[p] = p == counter
          ? _Linear(const {}, 1, 0)
          : _startOf(p).plus(start, -times).plus(_Linear(const {}, times, 0));
    }
    return true;
  }

  /// What [parameter] is before the first trip.
  _Linear _startOf(ValueId parameter) => switch (entered[parameter]!) {
    final v => switch (_ops[v]) {
      ConstI64(:final bits) => _Linear(const {}, 0, bits),
      _ => _Linear({v: 1}, 0, 0),
    },
  };

  bool _tests() {
    for (final (tested, holds) in tests) {
      final condition = this[tested];
      if (_isFixed(tested)) {
        conditions.add((tested, holds));
        continue;
      }
      if (condition is! CompareI64) return false;
      final CompareI64(:left, :right) = condition;
      if (_isFixed(left) && _isFixed(right)) {
        conditions.add((tested, holds));
        continue;
      }
      if (condition is EqualI64) return false;
      if (holds) {
        if (!_stays(right) || !_reads(left, right)) return false;
      } else if (condition is SignedLessI64 &&
          _stays(left) &&
          _reads(right, left, past: 1)) {
        // What is not above a limit is one less than what is below it.
      } else if (!_isFromStart(condition)) {
        return false;
      }
    }
    return limits.isNotEmpty;
  }

  /// Whether [v] is a sum of what no trip changes.
  bool _stays(ValueId v) => linear(v)?.steps == 0;

  /// Adds that [v] has to be below [limit], or not above it if [past] is one,
  /// if it goes up with the counter. A limit is then above all but [past] of
  /// up to two steps more than the counter.
  bool _reads(ValueId v, ValueId limit, {int past = 0}) {
    final sum = linear(v);
    if (sum == null || !_steady.contains(sum.steps)) return false;
    final more = sum.number - past;
    final isNear =
        sum.steps == 1 &&
        sum.terms.isEmpty &&
        sum.number >= 0 &&
        more <= 2 * step;
    var from = _Linear(const {}, 0, 0);
    if (!isNear) {
      _addStart(sum);
      from = sum.plus(_Linear(const {}, sum.steps, 0), -1);
    } else if (more > ahead) {
      ahead = more;
    }
    final isKnown = limits.any(
      (l) =>
          l.limit == limit &&
          l.steps == sum.steps &&
          l.from.plus(from, -1).isZero,
    );
    if (!isKnown) limits.add((from: from, steps: sum.steps, limit: limit));
    return true;
  }

  /// Whether [test] never holds where all that it can read begins at zero or
  /// above.
  bool _isFromStart(CompareI64 test) {
    final sum = linear(test.left);
    if (test is! SignedLessI64 || _number(test.right) != 0) return false;
    if (sum == null || !_steady.contains(sum.steps)) return false;
    if (!sum.isCounter) _addStart(sum);
    return true;
  }

  void _addStart(_Linear sum) {
    if (starts.every((s) => !s.plus(sum, -1).isZero)) starts.add(sum);
  }

  /// Whether [v] is a number or from outside the loop.
  bool _isFixed(ValueId v) => !_homes.contains(v) || this[v] is ConstI64;

  WordOp? operator [](ValueId v) => _inside[v] ?? _ops[v];

  /// The comparison that [v] makes, and whether it holds where [v] is true.
  (ValueId, {bool holds}) test(ValueId v) => switch (this[v]) {
    EqualI64(:final left, :final right)
        when this[left] is Comparison && _number(right) == 0 =>
      (left, holds: false),
    _ => (v, holds: true),
  };

  bool isInside(ValueId v) => _homes.contains(v);

  /// How [v] follows from the counter, or null if it does not by sums alone.
  _Linear? linear(ValueId v) => _linear.putIfAbsent(v, () {
    if (counters[v] case final known?) return known;
    if (!_isFixed(v) || this[v] is ConstI64) return _inLoop(v);
    return _Linear({v: 1}, 0, 0);
  });

  _Linear? _inLoop(ValueId v) {
    switch (this[v]) {
      case ConstI64(:final bits):
        return _Linear(const {}, 0, bits);
      case CopyI64(:final value):
        return linear(value);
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

  int? _number(ValueId v) => switch (this[v]) {
    ConstI64(:final bits) => bits,
    _ => null,
  };

  _Linear? _sum(ValueId? base, ValueId other, int factor) {
    final from = base == null ? _Linear(const {}, 0, 0) : linear(base);
    final by = linear(other);
    return from == null || by == null ? null : from.plus(by, factor);
  }
}

/// One way through a loop of the blocks [_inside].
final class _Trip(
  final BlockTable<BasicBlock<WordOp>> _blocks,
  final BlockTable<List<BasicBlock<WordOp>>> _incoming,
  final Set<BlockId> _inside,
) {
  final definitions = <(ValueId, WordOp)>[];

  /// What a trip tests to go on, and whether it does so if that is true.
  final tests = <(ValueId, bool)>[];

  /// The way to the next trip.
  Edge? back;
  var _passed = 0;

  /// Whether each trip from [header] on takes one way.
  bool follow(BasicBlock<WordOp> header) {
    BasicBlock<WordOp>? block = header;
    while (block != null) {
      _pass(block);
      final end = block.end;
      final inside = end.edges.where((e) => _inside.contains(e.block)).toList();
      if (end is Branch && inside.length == 2) {
        block = _choice(end);
        continue;
      }
      if (inside.length != 1) return false;
      final next = inside.single;
      if (end is Branch) tests.add((end.condition, next == end.yes));
      if (next.block == header.id) back = next;
      block = _incoming[next.block]!.length == 1 ? _enter(next) : null;
    }
    return back != null && _passed == _inside.length;
  }

  void _pass(BasicBlock<WordOp> block) {
    _passed++;
    definitions.addAll(block.definitions);
  }

  BasicBlock<WordOp> _enter(Edge edge) {
    final next = _blocks[edge.block]!;
    for (final (i, p) in next.parameters.indexed) {
      definitions.add((p, CopyI64(edge.arguments[i])));
    }
    return next;
  }

  /// Computes both arms of [branch], and what the block after them takes as a
  /// choice.
  BasicBlock<WordOp>? _choice(Branch branch) {
    final yes = _arm(branch.yes), no = _arm(branch.no);
    if (yes == null || no == null || yes.block != no.block) return null;
    if (_incoming[yes.block]!.length != 2) return null;
    final next = _blocks[yes.block]!;
    for (final (i, p) in next.parameters.indexed) {
      final (a, b) = (yes.arguments[i], no.arguments[i]);
      final choice = a == b ? CopyI64(a) : SelectI64(branch.condition, a, b);
      definitions.add((p, choice));
    }
    return next;
  }

  /// Where [edge] leads after blocks that only compute, which every trip then
  /// does.
  Edge? _arm(Edge edge) {
    if (_incoming[edge.block]!.length != 1) return edge;
    BasicBlock<WordOp>? block = _enter(edge);
    while (block != null && block.definitions.every((d) => d.$2 is ComputeOp)) {
      _pass(block);
      switch (block.end) {
        case Jump(edge: final next):
          return next;
        case final Branch inner:
          block = _choice(inner);
        default:
          return null;
      }
    }
    return null;
  }
}
