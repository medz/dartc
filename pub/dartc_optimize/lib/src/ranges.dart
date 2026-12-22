part of '../dartc_optimize.dart';

/// Removes tests of integers that every path to them has already decided,
/// such as the index checks of a loop that counts up to a length. A quotient
/// that needs no rounding toward zero becomes a shift.
MirFunction _decideRanges(MirFunction body) {
  bool compares(MirOp op) =>
      op is IntBelow || op is IntLess || op is IntQuotient;
  if (body.blocks.length < 3 ||
      !body.blocks.any((b) => b.definitions.any((d) => compares(d.$2)))) {
    return body;
  }
  final ranges = _Ranges(body);
  final ends = {
    for (final b in body.blocks)
      if (b.end case final Branch end)
        if (ranges._decides(b.id, end.condition) case final holds?)
          b.id: Jump(holds ? end.yes : end.no),
  };
  final shifts = {
    for (final b in body.blocks)
      for (final (id, op) in b.definitions)
        if (op is IntQuotient) id: ?ranges._shifts(b.id, op),
  };
  if (ends.isEmpty && shifts.isEmpty) return body;
  var next = body.valueLimit;
  final live = _reachable([
    for (final b in body.blocks)
      BasicBlock(
        b.id,
        b.parameters,
        [
          for (final (id, op) in b.definitions)
            if (shifts[id] case final distance?) ...[
              (ValueId(next), IntLiteral(distance)),
              (id, IntShiftRight((op as IntQuotient).left, ValueId(next++))),
            ] else
              (id, op),
        ],
        ends[b.id] ?? b.end,
        cold: b.cold,
      ),
  ]);
  return body.withBlocks(pruneScalars(live.toList()));
}

/// Drop scalars that nothing uses. Returns, branches and arguments
/// on every outgoing edge are uses, including those on back edges.
List<BasicBlock<MirOp>> pruneScalars(List<BasicBlock<MirOp>> blocks) {
  final tests = <ValueId, MirOp>{}, pending = <ValueId>[];
  for (final b in blocks) {
    for (final (v, op) in b.definitions) {
      if (op is ScalarOp) {
        tests[v] = op;
      } else {
        pending.addAll(op.inputs);
      }
    }
    if (b.end case Return(:final value)) pending.add(value);
    if (b.end case Branch(:final condition)) pending.add(condition);
    for (final e in b.end.edges) {
      pending.addAll(e.arguments);
    }
  }
  while (pending.isNotEmpty) {
    final op = tests.remove(pending.removeLast());
    if (op != null) pending.addAll(op.inputs);
  }
  return [
    for (final b in blocks)
      BasicBlock(
        b.id,
        b.parameters,
        b.definitions.where((d) => !tests.containsKey(d.$1)),
        b.end,
        cold: b.cold,
      ),
  ];
}

/// Where control stands in a block. An edge out of it also knows how the test
/// at the end of the block came out.
enum _Stage() {
  start,
  end,
  yes,
  no,
}

typedef _Point = (BlockId, _Stage);

/// A value lies at or below a base plus an offset, or at or above it. Without a
/// base it is a number. The bound holds from its point on, if `natural` is
/// not negative there.
typedef _Bound = ({_Point point, ValueId? base, int offset, ValueId? natural});

/// Whether a value is at most (or at least) another value plus a distance.
/// Without another value the distance is the bound.
typedef _Claim = (ValueId, ValueId?, {bool above, _Point at});

const _least = -0x8000000000000000, _greatest = 0x7fffffffffffffff;

/// No length in the address space reaches this.
const _longest = 1 << 62;

/// Proves inequalities between SSA values on demand, along the paths of the
/// function. A parameter of a block meets a bound if every argument does. In
/// a loop this is an induction over the arrivals at the header, so a proof
/// can use its own claim about an earlier arrival.
///
/// All sums are exact here. A sum of the program counts as one only where it
/// is proved not to wrap.
final class _Ranges(final MirFunction _body) {
  late final _graph = _LoopGraph(_body);
  late final _dominators = Dominators(_body.blocks);
  final _homes = <ValueId, BlockId>{};
  final _upper = <ValueId, List<_Bound>>{};
  final _lower = <ValueId, List<_Bound>>{};

  /// The values that each differs from, from a point on.
  final _others = <ValueId, List<(_Point, ValueId)>>{};

  /// Low bits of values that are zero from a point on.
  final _zeros = <ValueId, List<(_Point, int)>>{};

  /// The claims under proof, by the number of joins crossed before each.
  final _active = <_Claim, ({int distance, int joins, int depth})>{};

  /// The distance each claim held or failed with. What rests on a claim under
  /// proof holds only while that does, and not before as many joins.
  final _held = <_Claim, ({int distance, int? joins})>{};
  final _failed = <_Claim, int>{};

  /// The entries of [_held] that rest on a claim under proof, in order, and
  /// those of [_failed] that such a claim can have caused.
  final _resting = <_Claim>[], _tried = <_Claim, int>{};
  var _joins = 0;

  /// The depth of the outermost claim that the proof at hand rests on.
  var _rests = _nothing;
  static const _nothing = 1 << 62;

  this {
    for (final b in _body.blocks) {
      for (final p in b.parameters) {
        _homes[p] = b.id;
      }
      for (final (id, op) in b.definitions) {
        _homes[id] = b.id;
        final point = (b.id, _Stage.end);
        if (op case NewArray(:final length) || NewByteList(:final length)) {
          _between(length, point, 0, _longest);
        }
      }
      if (b.end case Branch(:final condition, :final yes, :final no)
          when yes.block != no.block) {
        for (final (edge, stage) in [(yes, _Stage.yes), (no, _Stage.no)]) {
          final holds = stage == .yes;
          _learn((b.id, stage), condition, holds);
          if (_graph.incoming[edge.block]!.length == 1) {
            _learn((edge.block, .start), condition, holds);
          }
        }
      }
    }
  }

  void _bound(
    Map<ValueId, List<_Bound>> side,
    ValueId v,
    _Point point,
    ValueId? base,
    int offset, [
    ValueId? natural,
  ]) => (side[v] ??= []).add((
    point: point,
    base: base,
    offset: offset,
    natural: natural,
  ));

  void _between(ValueId v, _Point point, int low, int high) {
    _bound(_lower, v, point, null, low);
    _bound(_upper, v, point, null, high);
  }

  void _learn(_Point point, ValueId condition, bool holds) {
    if (!holds) _between(condition, point, 0, 0);
    if (_graph.ops[condition] case WordEquals(:final left, :final right)
        when !holds) {
      (_others[left] ??= []).add((point, right));
      (_others[right] ??= []).add((point, left));
    }
    switch (_graph.ops[condition]) {
      case IntAnd(:final left, :final right) when !holds:
        if (_literal(right) case final mask?) {
          (_zeros[left] ??= []).add((point, mask));
        }
      case IntModulo(:final left, :final right) when !holds:
        if (_literal(right) case final n? when n & (n - 1) == 0) {
          (_zeros[left] ??= []).add((point, n - 1));
        }
      case WordEquals(:final left, :final right)
          when holds && _literalIs(_graph.ops[right], 0):
        _learn(point, left, false);
      case WordEquals(:final left, :final right)
          when _literalIs(_graph.ops[right], 0):
        _learn(point, left, true);
      case WordEquals(:final left, :final right) when holds:
        _bound(_upper, left, point, right, 0);
        _bound(_lower, left, point, right, 0);
        _bound(_upper, right, point, left, 0);
        _bound(_lower, right, point, left, 0);
      case IntLess(:final left, :final right) when holds:
        _bound(_upper, left, point, right, -1);
        _bound(_lower, right, point, left, 1);
      case IntLess(:final left, :final right):
        _bound(_lower, left, point, right, 0);
        _bound(_upper, right, point, left, 0);
      // An unsigned test says something about signed words only below a
      // bound that is not negative.
      case IntBelow(:final left, :final right) when holds:
        _bound(_upper, left, point, right, -1, right);
        _bound(_lower, left, point, null, 0, right);
        _bound(_lower, right, point, left, 1, right);
      default:
        break;
    }
  }

  /// The distance of the shift that computes [op] exactly or, for a dividend
  /// that is not negative, rounds down as toward zero.
  int? _shifts(BlockId block, IntQuotient op) {
    final n = _literal(op.right), at = (block, _Stage.start);
    if (n == null || n <= 0 || n & (n - 1) != 0) return null;
    final exact = (_zeros[op.left] ?? const <(_Point, int)>[]).any(
      (z) => z.$2 & (n - 1) == n - 1 && _reaches(z.$1, at),
    );
    return exact || _natural(op.left, at) ? n.bitLength - 1 : null;
  }

  bool? _decides(BlockId block, ValueId condition) {
    final at = (block, _Stage.end);
    switch (_graph.ops[condition]) {
      case WordEquals(:final left, :final right)
          when _literalIs(_graph.ops[right], 0):
        final holds = _decides(block, left);
        if (holds != null) return !holds;
        final differs =
            _atLeast(left, null, 1, at) || _atMost(left, null, -1, at);
        return differs ? false : null;
      case IntLess(:final left, :final right):
        if (_atMost(left, right, -1, at)) return true;
        return _atLeast(left, right, 0, at) ? false : null;
      case IntBelow(:final left, :final right):
        return _natural(left, at) && _atMost(left, right, -1, at) ? true : null;
      default:
        return null;
    }
  }

  bool _natural(ValueId v, _Point at) => _atLeast(v, null, 0, at);

  bool _atMost(ValueId v, ValueId? base, int distance, _Point at) =>
      _holds((v, base, above: false, at: at), distance);

  bool _atLeast(ValueId v, ValueId? base, int distance, _Point at) =>
      _holds((v, base, above: true, at: at), distance);

  int? _literal(ValueId? v) => switch (_graph.ops[v]) {
    IntLiteral(:final value) => value,
    _ => null,
  };

  /// Whether [a] says at least as much as [b].
  bool _implies(int a, int b, {required bool above}) => above ? a >= b : a <= b;

  bool _holds(_Claim claim, int distance) {
    final (v, base, :above, :at) = claim;
    if (_literal(base) case final n?) {
      return switch (_sum(n, distance)) {
        final total? => _holds((v, null, above: above, at: at), total),
        null => false,
      };
    }
    if (base == null) {
      if (distance == (above ? _least : _greatest)) return true;
      if (_literal(v) case final n?) {
        return _implies(n, distance, above: above);
      }
    }
    if (v == base) return _implies(0, distance, above: above);
    if (_active[claim] case final outer?) {
      _rests = min(_rests, outer.depth);
      return _joins > outer.joins &&
          _implies(outer.distance, distance, above: above);
    }
    if (_held[claim] case (distance: final known, :final joins)
        when (joins ?? 0) <= _joins &&
            _implies(known, distance, above: above)) {
      if (joins != null) _rests = 0;
      return true;
    }
    bool fails(Map<_Claim, int> known) => switch (known[claim]) {
      final least? => _implies(distance, least, above: above),
      null => false,
    };
    if (fails(_failed)) return false;
    if (fails(_tried)) {
      _rests = 0;
      return false;
    }
    return _prove(claim, distance);
  }

  bool _prove(_Claim claim, int distance) {
    final outside = _rests, depth = _active.length, first = _resting.length;
    _rests = _nothing;
    _active[claim] = (distance: distance, joins: _joins, depth: depth);
    final (v, base, :above, :at) = claim;
    final holds =
        _follows(claim, distance) ||
        _defined(v, base, distance, at, above: above) ||
        _measured(claim, distance) ||
        _stopsShort(claim, distance) ||
        _arrives(claim, distance);
    _active.remove(claim);
    final alone = _rests >= depth;
    if (holds) {
      _held[claim] = (distance: distance, joins: alone ? null : _joins);
      if (alone) {
        for (final c in _resting.skip(first)) {
          if (_held[c] case (:final distance, joins: _)?) {
            _held[c] = (distance: distance, joins: null);
          }
        }
        _resting.length = first;
      } else {
        _resting.add(claim);
      }
    } else {
      _resting.skip(first).forEach(_held.remove);
      _resting.length = first;
      (alone ? _failed : _tried)[claim] = distance;
    }
    if (depth == 0) _tried.clear();
    _rests = alone ? outside : min(outside, _rests);
    return holds;
  }

  /// Continues at [next], which bounds the value of the claim up to [offset].
  bool _through(ValueId? next, int offset, _Claim claim, int distance) {
    final (_, base, :above, :at) = claim;
    final left = _difference(distance, offset);
    if (left == null) {
      // Past the end of the words lies what every word meets or none does.
      return next != null && base == null && offset < 0 != above;
    }
    if (next != null) return _holds((next, base, above: above, at: at), left);
    // A number bounds the value. It must bound the base from the other side.
    if (base == null) return _implies(0, left, above: above);
    return left != _least && _holds((base, null, above: !above, at: at), -left);
  }

  /// What the tests on the way here say.
  bool _follows(_Claim claim, int distance) {
    final (v, _, :above, :at) = claim;
    for (final b in (above ? _lower : _upper)[v] ?? const <_Bound>[]) {
      if (_reaches(b.point, at) &&
          (b.natural == null || _natural(b.natural!, at)) &&
          _through(b.base, b.offset, claim, distance)) {
        return true;
      }
    }
    return false;
  }

  /// A base that is itself a sum with a number moves the distance.
  bool _measured(_Claim claim, int distance) {
    final (v, base, :above, :at) = claim;
    if (_graph.ops[base] case IntAdd(:final left, :final right)) {
      final n = _literal(right);
      final total = n == null ? null : _sum(distance, n);
      return total != null &&
          _moves(left, n!, at) &&
          _holds((v, left, above: above, at: at), total);
    }
    return false;
  }

  /// A parameter that reaches a value at most, and differs from it here, is
  /// still on its way.
  bool _stopsShort(_Claim claim, int distance) {
    final (v, _, :above, :at) = claim;
    final start = (_homes[v]!, _Stage.start);
    if (at == start || _graph.ops.containsKey(v)) return false;
    for (final (point, other) in _others[v] ?? const <(_Point, ValueId)>[]) {
      if (_reaches(point, at) &&
          _known(other, start.$1) &&
          _through(other, above ? 1 : -1, claim, distance) &&
          _holds((v, other, above: above, at: start), 0)) {
        return true;
      }
    }
    return false;
  }

  bool _reaches(_Point from, _Point at) {
    final (block, stage) = from;
    if (block == at.$1) {
      return stage == at.$2 || stage.index < 2 && stage.index < at.$2.index;
    }
    return stage.index < 2 && _dominators.dominates(block, at.$1);
  }

  /// What the operation says that computes the value.
  bool _defined(
    ValueId v,
    ValueId? base,
    int distance,
    _Point at, {
    required bool above,
  }) {
    final claim = (v, base, above: above, at: at);
    bool within(int low, int high) =>
        _through(null, above ? low : high, claim, distance);
    switch (_graph.ops[v]) {
      case IntLiteral(:final value):
        return within(value, value);
      case IntAdd(:final left, :final right):
        if (_literal(right) case final n?) {
          return _moves(left, n, at) && _through(left, n, claim, distance);
        }
        if (_literal(left) case final n?) {
          return _moves(right, n, at) && _through(right, n, claim, distance);
        }
        return above &&
            [left, right].every(
              (v) => _natural(v, at) && _atMost(v, null, _longest - 1, at),
            ) &&
            (_through(left, 0, claim, distance) ||
                _through(right, 0, claim, distance));
      case IntSubtract(:final left, :final right):
        if (_literal(right) case final n? when n != _least) {
          return _moves(left, -n, at) && _through(left, -n, claim, distance);
        }
        if (!_natural(right, at)) return false;
        return above
            ? _atMost(right, left, 0, at) && within(0, 0)
            : _natural(left, at) && _through(left, 0, claim, distance);
      case IntMultiply(:final left, :final right):
        final n = _literal(right);
        return base == null &&
            n != null &&
            n > 0 &&
            _scaled(left, n, distance, at, above: above);
      case IntShiftLeft(:final left, :final right):
        final n = _literal(right);
        return base == null &&
            n != null &&
            n < 63 &&
            _scaled(left, 1 << n, distance, at, above: above);
      case IntAnd(:final left, :final right):
        return [left, right].any(
          (v) =>
              _natural(v, at) &&
              (above ? within(0, 0) : _through(v, 0, claim, distance)),
        );
      case IntModulo(:final right):
        return above ? within(0, 0) : _through(right, -1, claim, distance);
      case IntQuotient(:final left):
        return _natural(left, at) &&
            (above ? within(0, 0) : _through(left, 0, claim, distance));
      case IntShiftRight(:final left):
        return _natural(left, at) &&
            (above ? within(0, 0) : _through(left, 0, claim, distance));
      case IntLess() || IntBelow() || WordEquals() || IsNull():
        return within(0, 1);
      case ReadByte():
        return within(0, 255);
      case StringLength() || ElementCount():
        return within(0, _longest);
      default:
        return false;
    }
  }

  /// Whether [n] times [v] stays among the words and on that side of
  /// [distance].
  bool _scaled(
    ValueId v,
    int n,
    int distance,
    _Point at, {
    required bool above,
  }) {
    final quotient = distance ~/ n, rest = distance.remainder(n).sign;
    return above
        ? _atMost(v, null, rest < 0 ? quotient - 1 : quotient, at) &&
              _atLeast(v, null, _least ~/ n, at)
        : _atLeast(v, null, rest > 0 ? quotient + 1 : quotient, at) &&
              _atMost(v, null, _greatest ~/ n, at);
  }

  /// Whether adding [n] to [v] stays among the words.
  bool _moves(ValueId v, int n, _Point at) => n < 0
      ? _atLeast(v, null, _least - n, at)
      : _atMost(v, null, _greatest - n, at);

  /// A parameter meets the claim if the argument of every edge does.
  bool _arrives(_Claim claim, int distance) {
    final (v, base, :above, :at) = claim;
    final home = _homes[v]!;
    if (at != (home, _Stage.start)) {
      return !_graph.ops.containsKey(v) &&
          _known(base, home) &&
          _holds((v, base, above: above, at: (home, .start)), distance);
    }
    final parameters = _graph.blocks[home]!.parameters;
    final index = parameters.indexOf(v), entry = _body.blocks.first.id;
    if (index < 0 || home == entry) return false;
    final other = base == null ? -1 : parameters.indexOf(base);
    _joins++;
    final holds = _graph.incoming[home]!.every((from) {
      if (!_dominators.reaches(from.id)) return true;
      for (final (i, edge) in from.end.edges.indexed) {
        if (edge.block != home) continue;
        final stage = switch (from.end) {
          Branch() => i == 0 ? _Stage.yes : _Stage.no,
          _ => _Stage.end,
        };
        final to = other < 0 ? base : edge.arguments[other];
        final next = (edge.arguments[index], to);
        if (!_holds((
          next.$1,
          next.$2,
          above: above,
          at: (from.id, stage),
        ), distance)) {
          return false;
        }
      }
      return true;
    });
    _joins--;
    return holds;
  }

  /// Whether [base] has its value when control enters [block].
  bool _known(ValueId? base, BlockId block) =>
      base == null ||
      _dominators.dominates(_homes[base]!, block) &&
          (_homes[base] != block || !_graph.ops.containsKey(base));

  static int? _sum(int a, int b) {
    final sum = a + b;
    return (a ^ sum) & (b ^ sum) < 0 ? null : sum;
  }

  static int? _difference(int a, int b) {
    final difference = a - b;
    return (a ^ b) & (a ^ difference) < 0 ? null : difference;
  }
}
