part of '../dartc_optimize.dart';

/// Computes each pure word once on every path that computes it again, and
/// decides at compile time what follows from literals and from the branches
/// already taken.
MirFunction _numberValues(MirFunction body) {
  if (body.blocks.length == 1 && body.blocks.single.definitions.length < 2) {
    return body;
  }
  final numbers = _Numbers(body);
  return numbers.changed ? numbers.result() : body;
}

/// What an operation computes, apart from where it stands. A literal operand
/// counts by its number, so that two literals of one number are the same.
typedef _Expression = (Object, Object?, Object?);

/// A shorter way to compute the same word.
sealed class _Simpler();

final class _Same(final ValueId value) extends _Simpler;

final class _Number(final int value) extends _Simpler;

final class _WithNumber(
  final ValueId left,
  final int right,
  final BinaryWord Function(ValueId, ValueId) op,
) extends _Simpler;

final class _Other(final MirOp op) extends _Simpler;

final class _Numbers(final MirFunction _body) {
  late final _dominators = _body.dominators;
  late final _graph = _LoopGraph(_body);
  late final _names = ValueTable<ValueId>(_body.valueLimit);
  late final _ops = ValueTable<MirOp>(_body.valueLimit);

  /// The parameters that are literals.
  final _literals = <ValueId, MirOp>{};
  final _first = <_Expression, List<(BlockId, ValueId)>>{};

  /// A comparison that an earlier block has made. It is made again, since a
  /// branch keeps the flags and not the result.
  final _tests = <ValueId, ValueId>{};

  /// The number that a value is in the blocks that each block dominates.
  final _equal = <ValueId, List<(BlockId, int)>>{};

  /// Whether a value is other than zero in the blocks that each block dominates.
  final _truth = <ValueId, List<(BlockId, bool)>>{};
  final _definitions = <BlockId, List<(ValueId, MirOp)>>{};
  final _ends = <BlockId, Transfer>{};
  late var _next = _body.valueLimit;
  late BlockId _block;
  var changed = false;

  this {
    _unite();
    _dropParameters();
    for (final id in _dominators.order) {
      _enter(id);
    }
  }

  /// Makes one of the parameters of a block that are always equal, such as the
  /// counter of a loop and the length of a list that it fills. All of them
  /// count as equal until an edge gives two of them values that are not.
  void _unite() {
    final groups = {
      for (final b in _body.blocks.skip(1))
        if (b.parameters.length > 1)
          for (final p in b.parameters)
            if (_graph.arguments.containsKey(p)) p: b.id.index,
    };
    if (groups.isEmpty) return;
    Object operand(ValueId v) =>
        groups[v] ??
        switch (_graph.ops[v]) {
          IntLiteral(:final form) || NullLiteral(:final form) => form,
          _ => (v,),
        };
    Object given(ValueId v) => switch (_graph.ops[v]) {
      BinaryWord(:final form, :final left, :final right) => (
        form,
        operand(left),
        operand(right),
      ),
      _ => operand(v),
    };
    for (var count = 0; ;) {
      final next = <(int, Object?), int>{};
      int numbered(int group, Object? value) =>
          next.putIfAbsent((group, value), () => next.length);
      final split = {
        for (final MapEntry(key: p, value: group) in groups.entries)
          p: _graph.arguments[p]!
              .map(given)
              .fold(numbered(group, null), numbered),
      };
      groups.addAll(split);
      final now = split.values.toSet().length;
      if (now == count) break;
      count = now;
    }
    final first = <int, ValueId>{};
    groups.forEach((p, group) {
      final same = first.putIfAbsent(group, () => p);
      if (same == p) return;
      _names[p] = same;
      changed = true;
    });
  }

  /// A parameter that every edge gives the same value is that value. If each
  /// makes the same literal, the parameter's block makes it instead.
  void _dropParameters() {
    for (var again = true; again;) {
      again = false;
      for (final b in _body.blocks.skip(1)) {
        for (final p in b.parameters) {
          if (_names.containsKey(p) || _literals.containsKey(p)) continue;
          final sources = {
            for (final v in _graph.arguments[p] ?? const <ValueId>[]) _use(v),
          }..remove(p);
          if (sources.length == 1) {
            _names[p] = sources.single;
          } else if (_sameLiteral(sources) case final literal?) {
            _literals[p] = literal;
          } else {
            continue;
          }
          changed = again = true;
        }
      }
    }
  }

  MirOp? _sameLiteral(Set<ValueId> values) {
    final ops = [for (final v in values) _literals[v] ?? _graph.ops[v]];
    final first = ops.firstOrNull;
    return (first is IntLiteral || first is NullLiteral) &&
            ops.every((op) => op?.form == first!.form)
        ? first
        : null;
  }

  ValueId _use(ValueId v) {
    for (var next = _names[v]; next != null; next = _names[v]) {
      v = next;
    }
    return v;
  }

  void _enter(BlockId id) {
    _block = id;
    final block = _graph.blocks[id]!;
    if (_graph.incoming[id] case [final before]
        when id != _body.blocks.first.id) {
      if (_ends[before.id] ?? before.end
          case Branch(:final condition, :final yes, :final no)
          when yes.block != no.block) {
        _assume(_use(condition), yes.block == id);
      }
    }
    final definitions = _definitions[id] = [];
    for (final p in block.parameters) {
      if (_literals[p] case final literal?) _define(definitions, p, literal);
    }
    for (final (v, op) in block.definitions) {
      _define(definitions, v, op.withInputs(_use));
    }
    if (block.end case Branch(:final condition, :final yes, :final no)) {
      final holds = _decided(_use(condition));
      if (holds != null) {
        _ends[id] = Jump(holds ? yes : no);
        changed = true;
      }
    }
  }

  void _assume(ValueId v, bool holds) {
    v = _tests[v] ?? v;
    (_truth[v] ??= []).add((_block, holds));
    switch (_ops[v]) {
      case WordEquals(:final left, :final right):
        final n = _literal(right);
        if (n == 0) _assume(left, !holds);
        if (n != null && holds) (_equal[left] ??= []).add((_block, n));
      case IsNull(:final value):
        _assume(value, !holds);
      default:
        break;
    }
  }

  bool? _decided(ValueId condition) {
    if (_literal(condition) case final n?) return n != 0;
    for (final (above, holds)
        in _truth[_tests[condition] ?? condition] ??
            const <(BlockId, bool)>[]) {
      if (_dominators.dominates(above, _block)) return holds;
    }
    return null;
  }

  int? _literal(ValueId v) => switch (_ops[v]) {
    IntLiteral(:final value) => value,
    NullLiteral() => 0,
    _ => null,
  };

  /// The number that [v] is here, on every path.
  int? _known(ValueId v) {
    if (_literal(v) case final n?) return n;
    for (final (above, n) in _equal[v] ?? const <(BlockId, int)>[]) {
      if (_dominators.dominates(above, _block)) return n;
    }
    return null;
  }

  void _define(List<(ValueId, MirOp)> definitions, ValueId v, MirOp op) {
    if (op case ValueTag(:final value, :final tags, present: false)
        when _decided(value) ?? false) {
      op = ValueTag(value, tags, present: changed = true);
    }
    final simpler = switch (op) {
      BinaryWord() => _simplified(op),
      IntToDouble(:final value) => switch (_known(value)) {
        final n? => _Number(_bitsOf(n.toDouble())),
        null => null,
      },
      IsNull(:final value) => switch (_ops[value]) {
        NullLiteral() => _Number(1),
        StringLiteral() || ConstantReference() || NewInstance() => _Number(0),
        _ => switch (_decided(value)) {
          final present? => _Number(present ? 0 : 1),
          null => null,
        },
      },
      StringLength(:final value) => switch (_ops[value]) {
        ConstantReference(text: final s?) => _Number(s.length),
        _ => null,
      },
      ClassTag(:final receiver) => switch (_ops[receiver]) {
        NewInstance(:final classTag?) ||
        StaticCall(:final classTag?) => _Number(classTag),
        _ => null,
      },
      HalfOf(:final lanes, :final index) => switch (_ops[lanes]) {
        JoinedHalves(:final left, :final right) => _Same(
          index == 0 ? left : right,
        ),
        _ => null,
      },
      _ => null,
    };
    changed |= simpler != null;
    switch (simpler) {
      case _Same(:final value):
        _names[v] = value;
        return;
      case _Number(:final value):
        op = IntLiteral(value);
      case _WithNumber(:final left, :final right, op: final make):
        final literal = ValueId(_next++);
        definitions.add((literal, _ops[literal] = IntLiteral(right)));
        op = make(left, literal);
      case _Other(op: final other):
        op = other;
      case null:
        break;
    }
    if (_expression(op) case final expression?) {
      final equal = _first[expression] ??= [];
      for (final (above, value) in equal) {
        if (!_dominators.dominates(above, _block)) continue;
        if (above != _block && _isBit(op)) {
          _tests[v] = value;
          break;
        } else {
          _names[v] = value;
          changed = true;
          return;
        }
      }
      equal.add((_block, v));
    }
    _ops[v] = op;
    definitions.add((v, op));
  }

  _Expression? _expression(MirOp op) {
    Object operand(ValueId v) => switch (_ops[v]) {
      IntLiteral(:final value) => value,
      _ => (v,),
    };
    return switch (op) {
      BinaryWord(:final left, :final right) => (
        op.form,
        operand(left),
        operand(right),
      ),
      IsNull(:final value) ||
      IntToDouble(:final value) ||
      DoubleSqrt(:final value) => (op.runtimeType, value, null),
      HalfOf(lanes: final value) ||
      LanesRoot(lanes: final value) ||
      DoublesOf(singles: final value) ||
      SinglesOf(doubles: final value) => (op.form, value, null),
      ValueTag(:final value) ||
      ClassTag(receiver: final value) => (ClassTag, value, null),
      PayloadOf(:final object) => (PayloadOf, object, null),
      StringLength(:final value) => (StringLength, value, null),
      ElementCount(:final array) => (ElementCount, array, null),
      FromGeneral(:final value, :final to) => (FromGeneral, value, to),
      ProjectRecord(:final record, :final index) => (
        ProjectRecord,
        record,
        index,
      ),
      ConstantReference(:final symbol) => (ConstantReference, symbol, null),
      _ => null,
    };
  }

  _Simpler? _simplified(BinaryWord op) {
    final BinaryWord(:left, :right) = op;
    if ((_known(left), _known(right)) case (final a?, final b?)) {
      final n = _computed(op, a, b);
      return n == null ? null : _Number(n);
    }
    final a = _literal(left), b = _literal(right);
    return switch (op) {
      IntAdd() ||
      IntSubtract() ||
      IntOr() ||
      IntXor() ||
      IntShiftLeft() ||
      IntShiftRight() when b == 0 => _Same(left),
      IntAdd() || IntOr() || IntXor() when a == 0 => _Same(right),
      IntOr() when left == right => _Same(left),
      IntAdd() when b != null => switch (_distance(left)) {
        (final x, final n) when x != left => _moved(x, n + b),
        _ => null,
      },
      IntSubtract() when left != right => switch ((
        _distance(left),
        _distance(right),
      )) {
        ((final x, final m), (final y, final n)) when x == y => _Number(m - n),
        _ => null,
      },
      IntSubtract() ||
      IntXor() ||
      IntLess() ||
      IntBelow() when left == right => _Number(0),
      IntMultiply() || IntQuotient() when b == 1 => _Same(left),
      IntMultiply() when a == 1 => _Same(right),
      IntMultiply() || IntAnd() when a == 0 || b == 0 => _Number(0),
      IntAnd() when b == -1 || left == right => _Same(left),
      IntAnd() when a == -1 => _Same(right),
      IntAnd() when b == _low && _ops[left] is IntOr => _rotated(
        _ops[left],
        masked: true,
      ),
      IntAnd() when b != null => _unsigned(_ops[left], b),
      LanesArithmetic(operation: .and) =>
        _unsignedLanes(_ops[left], _ops[right]) ??
            _unsignedLanes(_ops[right], _ops[left]),
      IntOr() => _rotated(op, masked: false),
      IntModulo() when b == 1 => _Number(0),
      // Every int of this size is a double.
      IntDoubleEquals() when a != null && a.abs() <= 1 << 53 => _WithNumber(
        right,
        _bitsOf(a.toDouble()),
        DoubleEquals.new,
      ),
      DoubleArithmetic(operation: .divide)
          when b != null && _inverse(b) != null =>
        _WithNumber(
          left,
          _inverse(b)!,
          (x, y) => DoubleArithmetic(.multiply, x, y),
        ),
      WordEquals() when left == right => _Number(1),
      WordEquals() when b == 0 => switch (_ops[left]) {
        WordEquals(left: final x, right: final y)
            when _literal(y) == 0 && _isBit(_ops[x]) =>
          _Same(x),
        _ => null,
      },
      JoinedHalves() => switch ((_ops[left], _ops[right])) {
        (HalfOf(:final lanes, index: 0), final HalfOf upper)
            when upper.lanes == lanes && upper.index == 1 =>
          _Same(lanes),
        _ => null,
      },
      _ => null,
    };
  }

  _Simpler _moved(ValueId value, int distance) =>
      distance == 0 ? _Same(value) : _WithNumber(value, distance, IntAdd.new);

  /// Another value and how far [v] is from it, or itself.
  (ValueId, int) _distance(ValueId v) => switch (_ops[v]) {
    IntAdd(:final left, :final right) => switch (_literal(right)) {
      final n? => (left, n),
      null => (v, 0),
    },
    IntSubtract(:final left, :final right) => switch (_literal(right)) {
      final n? => (left, -n),
      null => (v, 0),
    },
    _ => (v, 0),
  };

  /// The bits of the double whose product with any other is its quotient by the
  /// one of [bits]: both are powers of two.
  static int? _inverse(int bits) {
    final exponent = bits >>> 52 & 0x7ff;
    return bits & 0xfffffffffffff == 0 && exponent > 0 && exponent < 0x7fe
        ? bits & 1 << 63 | 0x7fe - exponent << 52
        : null;
  }

  static bool _isBit(MirOp? op) =>
      op is WordEquals || op is IntLess || op is IntBelow || op is IsNull;

  static int? _computed(BinaryWord op, int a, int b) => switch (op) {
    IntAdd() => a + b,
    IntSubtract() => a - b,
    IntMultiply() => a * b,
    IntAnd() => a & b,
    IntOr() => a | b,
    IntXor() => a ^ b,
    IntShiftRight(:final signed) when b >= 0 => signed ? a >> b : a >>> b,
    // A count or divisor that its check refuses is never used.
    IntModulo() when b > 0 => a % b,
    IntQuotient() when b > 0 => a ~/ b,
    IntShiftLeft() when b >= 0 => a << b,
    IntLess() => a < b ? 1 : 0,
    IntBelow() =>
      a.isNegative == b.isNegative ? (a < b ? 1 : 0) : (b < 0 ? 1 : 0),
    WordEquals() => a == b ? 1 : 0,
    DoubleArithmetic(:final operation) => _floating(
      operation,
      _doubleOf(a),
      _doubleOf(b),
    ),
    DoubleLess(:final orEqual) =>
      _doubleOf(a) < _doubleOf(b) || orEqual && _doubleOf(a) == _doubleOf(b)
          ? 1
          : 0,
    DoubleEquals() => _doubleOf(a) == _doubleOf(b) ? 1 : 0,
    _ => null,
  };

  /// Which NaN an operation gives is up to the machine.
  static int? _floating(FloatArithmetic operation, double a, double b) {
    final result = switch (operation) {
      .add => a + b,
      .subtract => a - b,
      .multiply => a * b,
      .divide => a / b,
    };
    return result.isNaN ? null : _bitsOf(result);
  }

  static final _word = ByteData(8);
  static double _doubleOf(int bits) => (_word..setInt64(0, bits)).getFloat64(0);
  static int _bitsOf(double value) => (_word..setFloat64(0, value)).getInt64(0);

  bool _isKept(ValueId parameter) =>
      !_names.containsKey(parameter) && !_literals.containsKey(parameter);

  MirFunction result() {
    final kept = {
      for (final b in _body.blocks)
        b.id: [for (final p in b.parameters) _isKept(p)],
    };
    Transfer renamed(Transfer end) => mapTransfer(end, _use).mapEdges(
      (e) => Edge(e.block, [
        for (final (i, v) in e.arguments.indexed)
          if (kept[e.block]![i]) v,
      ]),
    );
    final blocks = _reachable([
      for (final b in _body.blocks)
        if (_definitions[b.id] case final definitions?)
          b.changed(
            parameters: b.parameters.where(_isKept),
            definitions: [
              for (final (v, op) in definitions) (v, op.withInputs(_use)),
            ],
            end: renamed(_ends[b.id] ?? b.end),
          ),
    ]);
    return _body.withBlocks(pruneScalars(blocks.toList()));
  }
}
