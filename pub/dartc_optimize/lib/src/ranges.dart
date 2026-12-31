part of '../dartc_optimize.dart';

/// Removes tests of integers that every path to them has already decided,
/// such as the index checks of a loop that counts up to a length. A quotient
/// that needs no rounding toward zero becomes a shift, and a shift whose
/// distance is below the width of a word takes only the low bits of that, which
/// is what a shift of the target does.
MirFunction _decideRanges(MirFunction body) {
  if (body.blocks.length < 3 || !_comparesAgain(body)) return body;
  final ranges = _Ranges(body);
  final ends = {
    for (final b in body.blocks)
      if (b.end case final Branch end)
        if (ranges._decides(b.id, end.condition) case final holds?)
          b.id: Jump(holds ? end.yes : end.no),
  };
  var next = body.valueLimit;
  List<(ValueId, MirOp)>? shifted(BlockId block, ValueId id, MirOp op) {
    switch (op) {
      case IntQuotient(:final left, :final right):
        if (ranges._shifts(block, op) case final distance?) {
          final by = ValueId(next++);
          return [(by, IntLiteral(distance)), (id, IntShiftRight(left, by))];
        }
        if (!op.natural && ranges._natural(left, _Point(block, .start))) {
          return [(id, IntQuotient(left, right, natural: true))];
        }
      case IntModulo(:final left, :final right, natural: false)
          when !ranges._isPower(right) &&
              ranges._natural(left, _Point(block, .start)):
        return [(id, IntModulo(left, right, natural: true))];
      case IntShiftLeft(:final right) || IntShiftRight(:final right)
          when ranges._isShort(block, right):
        final bits = ValueId(next++), by = ValueId(next++);
        return [
          (bits, IntLiteral(63)),
          (by, IntAnd(right, bits)),
          (id, op.withInputs((v) => v == right ? by : v)),
        ];
      default:
    }
    return null;
  }

  final shifts = {
    for (final b in body.blocks)
      for (final (id, op) in b.definitions) id: ?shifted(b.id, id, op),
  };
  if (ends.isEmpty && shifts.isEmpty) return body;
  final live = _reachable([
    for (final b in body.blocks)
      b.changed(
        definitions: [
          for (final d in b.definitions)
            if (shifts[d.$1] case final ops?) ...ops else d,
        ],
        end: ends[b.id] ?? b.end,
      ),
  ]);
  return body.withBlocks(pruneScalars(live));
}

const _least = -0x8000000000000000, _greatest = 0x7fffffffffffffff;

/// The greatest number whose square is a word.
const _root = 3037000499;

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
  late final _dominators = _body.dominators;
  final _upper = <ValueId, _Facts<_Bound>>{};
  final _lower = <ValueId, _Facts<_Bound>>{};

  /// The values that each differs from.
  final _others = <ValueId, _Facts<ValueId>>{};

  /// Low bits of values that are zero.
  final _zeros = <ValueId, _Facts<int>>{};

  /// The claims under proof, by the number of joins crossed before each.
  final _active = <_Claim, _Proof>{};

  /// The distance each claim held or failed with. What rests on a claim under
  /// proof holds only while that does, and not before as many joins.
  final _held = <_Claim, _Held>{};
  final _failed = <_Claim, int>{};

  /// The entries of [_held] that rest on a claim under proof, in order, and
  /// those of [_failed] that such a claim can have caused.
  final _resting = <_Claim>[], _tried = <_Claim, int>{};
  var _joins = 0;

  /// How many claims the proof at hand may still look at. What real programs
  /// need is far below this, and a chain of values that each follow from the
  /// one before is as long as the function.
  var _left = 0;

  /// The depth of the outermost claim that the proof at hand rests on.
  var _rests = _nothing;
  static const _nothing = 1 << 62;

  this {
    for (final b in _body.blocks) {
      for (final (_, op) in b.definitions) {
        if (op
            case NewArray(:final length) ||
                GrowArray(:final length) ||
                NewByteList(:final length)) {
          _between(length, _Point(b.id, .end), 0, _longest);
        } else if (op case WriteElement(:final index)) {
          // A storage write requires an index in bounds. Only a path that
          // has made the write may use that fact.
          _between(index, _Point(b.id, .end), 0, _longest - 1);
        }
      }
      if (b.end case Branch(:final condition, :final yes, :final no)
          when yes.block != no.block) {
        for (final (edge, stage) in [(yes, _Stage.yes), (no, _Stage.no)]) {
          final holds = stage == .yes;
          _learn(_Point(b.id, stage), condition, holds);
          if (_graph.incoming.count(edge.block) == 1) {
            _learn(_Point(edge.block, .start), condition, holds);
          }
        }
      }
    }
  }

  void _bound(
    Map<ValueId, _Facts<_Bound>> side,
    ValueId v,
    _Point point,
    ValueId? base,
    int offset,
  ) => _know(side, v, point, _Bound(base, offset));

  void _know<T>(
    Map<ValueId, _Facts<T>> facts,
    ValueId v,
    _Point point,
    T fact,
  ) => (facts[v] ??= _Facts(_dominators)).add(point, fact);

  void _between(ValueId v, _Point point, int low, int high) {
    _bound(_lower, v, point, null, low);
    _bound(_upper, v, point, null, high);
  }

  void _learn(_Point point, ValueId condition, bool holds) {
    if (!holds) _between(condition, point, 0, 0);
    if (_graph.ops[condition] case WordEquals(:final left, :final right)
        when !holds) {
      _know(_others, left, point, right);
      _know(_others, right, point, left);
    }
    switch (_graph.ops[condition]) {
      case IntAnd(:final left, :final right) when !holds:
        if (_literal(right) case final mask?) {
          _know(_zeros, left, point, mask);
        }
      case IntModulo(:final left, :final right) when !holds:
        if (_literal(right) case final n? when n & (n - 1) == 0) {
          _know(_zeros, left, point, n - 1);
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
        _stopAt(left, point, right);
      case IntLess(:final left, :final right):
        _bound(_lower, left, point, right, 0);
        _bound(_upper, right, point, left, 0);
      case IntBelow(:final left, :final right) when holds:
        _bound(_upper, left, point, right, -1);
        _bound(_lower, left, point, null, 0);
        _bound(_lower, right, point, left, 1);
        _stopAt(left, point, right);
        // A sum only wraps to an index from a negative word, which also is
        // at most as far beyond the length.
        if (_moved(left) case (final from, final n)) {
          _bound(_upper, from, point, right, -1 - n);
          if (n > 0) _bound(_lower, from, point, null, -n);
        }
      default:
        break;
    }
  }

  /// The distance of the shift that computes [op] exactly or, for a dividend
  /// that is not negative, rounds down as toward zero.
  int? _shifts(BlockId block, IntQuotient op) {
    final n = _literal(op.right), at = _Point(block, .start);
    if (n == null || n <= 0 || n & (n - 1) != 0) return null;
    final zeros = _zeros[op.left]?.at(at) ?? const <int>[];
    return zeros.any((z) => z & (n - 1) == n - 1) || _natural(op.left, at)
        ? n.bitLength - 1
        : null;
  }

  /// Whether [v] is a number of which only the low bits count in a remainder.
  bool _isPower(ValueId v) => switch (_literal(v)) {
    final n? => n & (n - 1) == 0,
    null => false,
  };

  /// Whether [count] is not a number or masked, and shown to be below 64.
  bool _isShort(BlockId block, ValueId count) {
    if (_graph.ops[count] case IntLiteral() || IntAnd()) return false;
    final at = _Point(block, .start);
    return _natural(count, at) && _atMost(count, null, 63, at);
  }

  bool? _decides(BlockId block, ValueId condition) {
    final at = _Point(block, .end);
    switch (_graph.ops[condition]) {
      case WordEquals(:final left, :final right)
          when _literalIs(_graph.ops[right], 0):
        final holds = _decides(block, left);
        return holds == null ? null : !holds;
      case IntLess(:final left, :final right):
        if (_atMost(left, right, -1, at)) return true;
        return _atLeast(left, right, 0, at) ? false : null;
      case IntBelow(:final left, :final right):
        return _natural(left, at) && _atMost(left, right, -1, at) ? true : null;
      default:
        return _isNotZero(condition, at) ? true : null;
    }
  }

  bool _natural(ValueId v, _Point at) => _atLeast(v, null, 0, at);

  bool _atMost(ValueId v, ValueId? base, int distance, _Point at) =>
      _holds(_Claim(v, base, above: false, at: at), distance);

  bool _atLeast(ValueId v, ValueId? base, int distance, _Point at) =>
      _holds(_Claim(v, base, above: true, at: at), distance);

  /// Another value and the number that is added to it to give [v].
  (ValueId, int)? _moved(ValueId? v) => switch (_graph.ops[v]) {
    IntAdd(:final left, :final right) => switch ((
      _literal(left),
      _literal(right),
    )) {
      (_, final n?) => (left, n),
      (final n?, _) => (right, n),
      _ => null,
    },
    IntSubtract(:final left, :final right) => switch (_literal(right)) {
      final n? when n != _least => (left, -n),
      _ => null,
    },
    _ => null,
  };

  int? _literal(ValueId? v) => switch (_graph.ops[v]) {
    IntLiteral(:final value) => value,
    _ => null,
  };

  /// Whether [a] says at least as much as [b].
  bool _implies(int a, int b, {required bool above}) => above ? a >= b : a <= b;

  bool _holds(_Claim claim, int distance) {
    final _Claim(value: v, :base, :above) = claim;
    if (_literal(base) case final n?) {
      return switch (_sum(n, distance)) {
        final total? => _holds(claim.of(v, null), total),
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
    if (_held[claim] case _Held(distance: final known, :final joins)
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
    if (depth == 0) _left = 128;
    if (_left == 0) {
      _rests = 0;
      return false;
    }
    _left--;
    _rests = _nothing;
    _active[claim] = _Proof(distance, _joins, depth);
    final holds =
        _follows(claim, distance) ||
        _defined(claim, distance) ||
        _measured(claim, distance) ||
        _stopsShort(claim, distance) ||
        _arrives(claim, distance);
    _active.remove(claim);
    final alone = _rests >= depth;
    if (holds) {
      _held[claim] = _Held(distance, alone ? null : _joins);
      if (alone) {
        for (final c in _resting.skip(first)) {
          if (_held[c] case _Held(:final distance)) {
            _held[c] = _Held(distance, null);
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
    final _Claim(:base, :above) = claim;
    final left = _difference(distance, offset);
    if (left == null) {
      // Past the end of the words lies what every word meets or none does.
      return next != null && base == null && offset < 0 != above;
    }
    if (next != null) return _holds(claim.of(next, base), left);
    // A number bounds the value. It must bound the base from the other side.
    if (base == null) return _implies(0, left, above: above);
    return left != _least &&
        _holds(_Claim(base, null, above: !above, at: claim.at), -left);
  }

  /// What the tests on the way here say.
  bool _follows(_Claim claim, int distance) {
    final _Claim(value: v, :above, :at) = claim;
    final bounds = (above ? _lower : _upper)[v]?.at(at) ?? const <_Bound>[];
    return bounds.any((b) => _through(b.base, b.offset, claim, distance));
  }

  /// A base that is itself a sum with a number moves the distance.
  bool _measured(_Claim claim, int distance) {
    final _Claim(value: v, :base, :at) = claim;
    if (_moved(base) case (final from, final n)) {
      final total = _sum(distance, n);
      return total != null &&
          _moves(from, n, at) &&
          _holds(claim.of(v, from), total);
    }
    return false;
  }

  /// A parameter that reaches a value at most, and differs from it here, is
  /// still on its way.
  bool _stopsShort(_Claim claim, int distance) {
    final _Claim(value: v, :above, :at) = claim;
    final start = _Point(_body.homes[v]!, .start);
    if (at == start || _graph.ops.containsKey(v)) return false;
    final others = _others[v]?.at(at) ?? const <ValueId>[];
    return others.any(
      (other) =>
          _known(other, start.block) &&
          _through(other, above ? 1 : -1, claim, distance) &&
          _holds(claim.of(v, other, start), 0),
    );
  }

  /// What the operation says that computes the value.
  bool _defined(_Claim claim, int distance) {
    final _Claim(value: v, :base, :above, :at) = claim;
    bool within(int low, int high) =>
        _through(null, above ? low : high, claim, distance);
    if (_moved(v) case (final from, final n)) {
      return _moves(from, n, at) && _through(from, n, claim, distance);
    }
    switch (_graph.ops[v]) {
      case IntLiteral(:final value):
        return within(value, value);
      case IntAdd(:final left, :final right):
        return above &&
            [left, right].every(
              (v) => _natural(v, at) && _atMost(v, null, _longest - 1, at),
            ) &&
            (_through(left, 0, claim, distance) ||
                _through(right, 0, claim, distance));
      case IntSubtract(:final left, :final right):
        if (_literal(left) case final n? when base == null && n >= 0) {
          // What is left of a number after a natural one is still a word.
          final rest = _difference(n, distance);
          return rest != null &&
              _natural(right, at) &&
              (above
                  ? _atMost(right, null, rest, at)
                  : _atLeast(right, null, rest, at));
        }
        if (!_natural(right, at)) return false;
        return above
            ? _atMost(right, left, 0, at) && within(0, 0)
            : _natural(left, at) && _through(left, 0, claim, distance);
      case IntMultiply(:final left, :final right):
        final n = _literal(right);
        if (n == null) {
          return base == null &&
              _implies(above ? 0 : _root * _root, distance, above: above) &&
              [
                left,
                right,
              ].every((v) => _natural(v, at) && _atMost(v, null, _root, at));
        }
        return base == null &&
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
      case IntLess() || IntCarry() || IntBelow() || WordEquals() || IsNull():
        return within(0, 1);
      case ReadByte():
        return within(0, 255);
      case ReadSpan(:final bytes, signed: false) when bytes < 8:
        return within(0, (1 << 8 * bytes) - 1);
      case BitCount(:final of, :final value):
        return within(0, of != .ones && _isNotZero(value, at) ? 63 : 64);
      case IntRotateRight32():
        return within(0, _low);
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
        ? _atLeast(v, null, rest > 0 ? quotient + 1 : quotient, at) &&
              _atMost(v, null, _greatest ~/ n, at)
        : _atMost(v, null, rest < 0 ? quotient - 1 : quotient, at) &&
              _atLeast(v, null, _least ~/ n, at);
  }

  /// Whether adding [n] to [v] stays among the words.
  bool _moves(ValueId v, int n, _Point at) => n < 0
      ? _atLeast(v, null, _least - n, at)
      : _atMost(v, null, _greatest - n, at);

  /// A parameter meets the claim if the argument of every edge does.
  bool _arrives(_Claim claim, int distance) {
    final _Claim(value: v, :base, :at) = claim;
    final home = _body.homes[v]!;
    final start = _Point(home, .start);
    if (at != start) {
      return !_graph.ops.containsKey(v) &&
          _known(base, home) &&
          _holds(claim.of(v, base, start), distance);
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
        final next = claim.of(
          edge.arguments[index],
          to,
          _Point(from.id, stage),
        );
        if (!_holds(next, distance)) {
          return false;
        }
      }
      return true;
    });
    _joins--;
    return holds;
  }

  /// Whether [base] has its value when control enters [block]. A literal
  /// stands for its number even if the comparison defines it later.
  bool _known(ValueId? base, BlockId block) =>
      base == null ||
      _graph.ops[base] is IntLiteral ||
      _dominators.dominates(_body.homes[base]!, block) &&
          (_body.homes[base] != block || !_graph.ops.containsKey(base));

  static int? _sum(int a, int b) {
    final sum = a + b;
    return (a ^ sum) & (b ^ sum) < 0 ? null : sum;
  }

  static int? _difference(int a, int b) {
    final difference = a - b;
    return (a ^ b) & (a ^ difference) < 0 ? null : difference;
  }
}
