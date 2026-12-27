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

  bool get isNumber => terms.isEmpty && steps == 0;
  bool get isCounter => terms.isEmpty && steps == 1 && number == 0;
  bool get isZero => isNumber && number == 0;
}

/// A loop whose trips all do the same and count up, and what every trip
/// tests. A branch that only chooses between values is a choice of these.
final class _Loop._(
  final BasicBlock<WordOp> before,
  final Edge entry,
  final BasicBlock<WordOp> header,
  final _Trip _trip,
  final AccessWidth width,
  final LirFunction _function,
) {
  final _linear = <ValueId, _Linear?>{};
  late final ValueId counter;

  /// What a trip adds to the counter: a power of two up to eight.
  late final int step;

  /// What the counter has to be below, and other conditions with whether
  /// they have to hold.
  final limits = <ValueId>{};
  final conditions = <_Tested>[];

  /// How much more than the counter a trip tests at most. From a step on, it
  /// asks whether there is another trip, which then can begin. Otherwise that
  /// finds out itself.
  var ahead = 0;
  final sums = <_Sum>[];

  /// What each trip does.
  List<(ValueId, WordOp)> get definitions => _trip.definitions;
  List<_Tested> get tests => _trip.tests;
  late final _inside = {for (final (id, op) in definitions) id: op};
  List<ValueId> get _back => _trip.back!.arguments;

  /// What each parameter is before the first trip.
  ValueId startOf(ValueId p) => entry.arguments[header.parameters.indexOf(p)];

  static _Loop? at(LirFunction f, BlockId id, Set<BlockId> inside) {
    final blocks = f.blockTable;
    final entries = f.incoming[id]!.where((b) => !inside.contains(b.id));
    final before = entries.singleOrNull;
    if (before == null || before.end is! Jump) return null;
    final entry = before.end.edges.single, header = blocks[id]!;
    final trip = _Trip(blocks, f.incoming, inside);
    if (!trip.follow(header)) return null;
    // Only memory traversals can be widened or folded. Prefer the width
    // of a store. Reads alone need a parameter besides the counter.
    AccessWidth? width;
    for (final (_, op) in trip.definitions) {
      if (op is StoreWord) {
        width = op.width;
        break;
      }
      if (op is LoadWord && header.parameters.length > 1) width ??= op.width;
    }
    if (width == null) return null;
    final loop = _Loop._(before, entry, header, trip, width, f);
    return loop._steps() && loop._tests() ? loop : null;
  }

  /// A floating addition needs a separate proof before changing the order.
  BinaryF64? floating;

  bool _steps() {
    ValueId? next;
    for (final (i, p) in header.parameters.indexed) {
      final value = _back[i], op = this[value];
      if (op is BinaryF64 && op.operation == .add && op.left == p) {
        if (header.parameters.length != 2) return false;
        floating = op;
      } else if (_sumOf(p, value) case final sum?) {
        sums.add(sum);
      } else {
        if (next != null) return false;
        counter = p;
        next = value;
      }
    }
    if (next == null) return false;
    final sum = linear(next);
    if (sum == null || sum.terms.isNotEmpty || sum.steps != 1) return false;
    step = sum.number;
    return const [1, 2, 4, 8].contains(step);
  }

  bool _tests() {
    for (final test in tests) {
      final _Tested(condition: tested, :holds) = test;
      final condition = this[tested];
      if (_isFixed(tested)) {
        conditions.add(test);
        continue;
      }
      if (condition is! CompareI64) return false;
      final CompareI64(:left, :right) = condition;
      if (_isFixed(left) && _isFixed(right)) {
        conditions.add(test);
        continue;
      }
      if (condition is EqualI64) return false;
      if (holds) {
        if (!_stays(right) || !_reads(left)) return false;
        _limit(right);
      } else if (condition is SignedLessI64 && _reads(right, past: 1)) {
        // What is not above a limit is one less than what is below it.
        if (!_stays(left)) return false;
        _limit(left);
      } else if (!_isFromStart(condition)) {
        return false;
      }
    }
    return limits.isNotEmpty;
  }

  /// A number that the counter has to be below, if one is known.
  int? most;

  void _limit(ValueId v) {
    if (!limits.add(v)) return;
    final n = _mostOf(v);
    if (n != null && (most == null || n < most!)) most = n;
  }

  /// A number that [v] is not above, if it is one or the lesser of two.
  int? _mostOf(ValueId v) {
    switch (_function.operations[v]) {
      case ConstI64(:final bits):
        return bits;
      case SelectI64(:final condition, :final ifTrue, :final ifFalse):
        if (_function.operations[condition]
            case SignedLessI64(:final left, :final right)
            when left == ifTrue && right == ifFalse) {
          return _mostOf(left) ?? _mostOf(right);
        }
        return null;
      case null:
        final block = _function.blockTable[_function.homes[v]!]!;
        final from = _function.incoming[block.id]?.singleOrNull?.end;
        if (from is Jump) {
          return _mostOf(
            from.edges.single.arguments[block.parameters.indexOf(v)],
          );
        }
        return null;
      default:
        return null;
    }
  }

  /// Whether [v] is a sum of what no trip changes.
  bool _stays(ValueId v) => linear(v)?.steps == 0;

  /// Whether [v] is the counter or up to two steps and [past] more. A limit is
  /// then above all but [past] of that.
  bool _reads(ValueId v, {int past = 0}) {
    final sum = linear(v);
    if (sum == null || sum.steps != 1 || sum.terms.isNotEmpty) return false;
    final more = sum.number - past;
    if (sum.number < 0 || more > 2 * step) return false;
    if (more > ahead) ahead = more;
    return true;
  }

  /// Whether [test] never holds, since the counter begins at zero or above.
  bool _isFromStart(CompareI64 test) =>
      test is SignedLessI64 &&
      _number(test.right) == 0 &&
      linear(test.left)?.isCounter == true;

  /// Whether [v] is a number or from outside the loop.
  bool _isFixed(ValueId v) => !isInside(v) || this[v] is ConstI64;

  WordOp? operator [](ValueId v) => _inside[v] ?? _function.operations[v];

  /// The comparison that [v] makes, and whether it holds where [v] is true.
  (ValueId, {bool holds}) test(ValueId v) => switch (this[v]) {
    EqualI64(:final left, :final right)
        when this[left] is Comparison && _number(right) == 0 =>
      (left, holds: false),
    _ => (v, holds: true),
  };

  bool isInside(ValueId v) =>
      _inside.containsKey(v) || header.parameters.contains(v);

  /// How [v] follows from the counter, or null if it does not by sums alone.
  _Linear? linear(ValueId v) => _linear.putIfAbsent(v, () {
    if (v == counter) return _Linear(const {}, 1, 0);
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
  final NumberedBlocks<WordOp> _blocks,
  final Incoming<WordOp> _incoming,
  final Set<BlockId> _inside,
) {
  final definitions = <(ValueId, WordOp)>[];

  /// What a trip tests to go on, and whether it does so if that is true.
  final tests = <_Tested>[];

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
      if (end is Branch) tests.add(_Tested(end.condition, next == end.yes));
      if (next.block == header.id) back = next;
      block = _incoming.count(next.block) == 1 ? _enter(next) : null;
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
    if (_incoming.count(yes.block) != 2) return null;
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
    if (_incoming.count(edge.block) != 1) return edge;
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

/// A condition that a loop tests, and whether it [holds] where it goes on.
final class _Tested(final ValueId condition, final bool holds);
