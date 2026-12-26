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

final class _Other(final MirOp op) extends _Simpler;

/// A [value] that holds in all that [block] dominates, and what else was known
/// of the same thing there.
final class _Fact(final BlockId block, final int value, final _Fact? before);

/// The last place so far that computes an expression.
final class _Places(var _Fact last);

final class _Numbers(final MirFunction _body) {
  late final _dominators = _body.dominators;
  late final _graph = _LoopGraph(_body);
  late final _names = ValueTable<ValueId>(_body.valueLimit);
  late final _ops = ValueTable<MirOp>(_body.valueLimit);

  /// The parameters that are literals.
  final _literals = <ValueId, MirOp>{};
  final _places = <_Expression, _Places>{};

  /// A comparison that an earlier block has made. It is made again, since a
  /// branch keeps the flags and not the result.
  final _tests = <ValueId, ValueId>{};

  /// The number that a value is.
  final _equal = <ValueId, _Fact>{};

  /// Whether a value is zero, as 0, or not.
  final _truth = <ValueId, _Fact>{};
  late final _definitions = BlockTable<List<(ValueId, MirOp)>>(
    _body.blockLimit,
  );
  final _ends = BlockTable<Transfer>();
  late var _next = _body.valueLimit;
  late BlockId _block;
  var changed = false;

  this {
    _unite();
    _dropParameters();
    // All that a block dominates follows it at once.
    for (final id in _dominators.dominated(_body.blocks.first.id)) {
      _enter(id);
    }
  }

  /// Makes one of the parameters of a block that are always equal, such as the
  /// counter of a loop and the length of a list that it fills. All of them
  /// count as equal until an edge gives two of them values that are not.
  void _unite() {
    final joins = [
      for (final b in _body.blocks.skip(1))
        if (b.parameters.length > 1)
          b.parameters.where(_graph.arguments.containsKey).toList(),
    ];
    if (joins.isEmpty) return;
    // Each parameter leads to the first one that counts as equal.
    final first = ValueTable<ValueId>(_body.valueLimit);
    for (final join in joins) {
      for (final p in join) {
        first[p] = join.first;
      }
    }
    for (var splits = true; splits;) {
      splits = false;
      final next = [for (final join in joins) _split(join, first)];
      for (final (i, join) in joins.indexed) {
        for (final (j, p) in join.indexed) {
          if (first[p] == next[i][j]) continue;
          first[p] = next[i][j];
          splits = true;
        }
      }
    }
    for (final join in joins) {
      for (final p in join) {
        if (first[p] == p) continue;
        _names[p] = first[p]!;
        changed = true;
      }
    }
  }

  /// The first of the parameters in [join] that is still equal to each, as far
  /// as [first] tells of what the edges give them.
  List<ValueId> _split(List<ValueId> join, ValueTable<ValueId> first) {
    final next = <ValueId>[];
    for (final p in join) {
      var same = p;
      for (var i = 0; i < next.length; i++) {
        final q = join[i];
        if (next[i] == q && first[p] == first[q] && _getEqual(p, q, first)) {
          same = q;
          break;
        }
      }
      next.add(same);
    }
    return next;
  }

  bool _getEqual(ValueId p, ValueId q, ValueTable<ValueId> first) {
    final a = _graph.arguments[p]!, b = _graph.arguments[q]!;
    for (var i = 0; i < a.length; i++) {
      final v = a[i], w = b[i];
      if (_isEqual(v, w, first)) continue;
      switch ((_graph.ops[v], _graph.ops[w])) {
        case (final BinaryWord x, final BinaryWord y)
            when x.form == y.form &&
                _isEqual(x.left, y.left, first) &&
                _isEqual(x.right, y.right, first):
          continue;
        default:
          return false;
      }
    }
    return true;
  }

  bool _isEqual(ValueId v, ValueId w, ValueTable<ValueId> first) {
    if (v == w) return true;
    if (first[v] case final a?) return a == first[w];
    return switch ((_graph.ops[v], _graph.ops[w])) {
      (IntLiteral(value: final a), IntLiteral(value: final b)) => a == b,
      (NullLiteral(), NullLiteral()) => true,
      _ => false,
    };
  }

  /// A parameter that every edge gives the same value is that value. If each
  /// makes the same literal, the parameter's block makes it instead.
  void _dropParameters() {
    for (var again = true; again;) {
      again = false;
      for (final b in _body.blocks.skip(1)) {
        for (final p in b.parameters) {
          if (_names.containsKey(p) || _literals.containsKey(p)) continue;
          final passed = _graph.arguments[p] ?? const [];
          if (_onlySource(p, passed) case final source?) {
            _names[p] = source;
          } else if (_sameLiteral(p, passed) case final literal?) {
            _literals[p] = literal;
          } else {
            continue;
          }
          changed = again = true;
        }
      }
    }
  }

  /// The value that all of [passed] are, but for [p] itself.
  ValueId? _onlySource(ValueId p, List<ValueId> passed) {
    ValueId? only;
    for (var i = 0; i < passed.length; i++) {
      final v = _use(passed[i]);
      if (v == p || v == only) continue;
      if (only != null) return null;
      only = v;
    }
    return only;
  }

  /// The literal that all of [passed] are, but for [p] itself.
  MirOp? _sameLiteral(ValueId p, List<ValueId> passed) {
    MirOp? first;
    for (var i = 0; i < passed.length; i++) {
      final v = _use(passed[i]);
      if (v == p) continue;
      final op = _literals[v] ?? _graph.ops[v];
      if (op is! IntLiteral && op is! NullLiteral) return null;
      if (first == null) {
        first = op;
      } else if (first.form != op!.form) {
        return null;
      }
    }
    return first;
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
    _truth[v] = _Fact(_block, holds ? 1 : 0, _here(_truth[v]));
    switch (_ops[v]) {
      case WordEquals(:final left, :final right):
        final n = _literal(right);
        if (n == 0) _assume(left, !holds);
        if (n != null && holds) {
          _equal[left] = _Fact(_block, n, _here(_equal[left]));
        }
      case IsNull(:final value):
        _assume(value, !holds);
      default:
        break;
    }
  }

  bool? _decided(ValueId condition) {
    if (_literal(condition) case final n?) return n != 0;
    final fact = _here(_truth[_tests[condition] ?? condition]);
    return fact == null ? null : fact.value != 0;
  }

  /// The last fact from [last] on that holds in this block.
  _Fact? _here(_Fact? last) {
    while (last != null && !_dominators.dominates(last.block, _block)) {
      last = last.before;
    }
    return last;
  }

  int? _literal(ValueId v) => switch (_ops[v]) {
    IntLiteral(:final value) => value,
    NullLiteral() => 0,
    _ => null,
  };

  /// The number that [v] is here, on every path.
  int? _known(ValueId v) => _literal(v) ?? _here(_equal[v])?.value;

  void _define(List<(ValueId, MirOp)> definitions, ValueId v, MirOp op) {
    if (op case ValueTag(:final value, :final tags, present: false)
        when _decided(value) ?? false) {
      op = ValueTag(value, tags, present: changed = true);
    }
    final simpler = switch (op) {
      BinaryWord() => _simplified(op),
      IntToDouble(:final value) => switch (_known(value)) {
        final n? => _number(_bitsOf(n.toDouble())),
        null => null,
      },
      IsNull(:final value) => switch (_ops[value]) {
        NullLiteral() => _number(1),
        StringLiteral() || ConstantReference() || NewInstance() => _number(0),
        _ => switch (_decided(value)) {
          final present? => _number(present ? 0 : 1),
          null => null,
        },
      },
      StringLength(:final value) => switch (_ops[value]) {
        ConstantReference(text: final s?) => _number(s.length),
        _ => null,
      },
      ClassTag(:final receiver) => switch (_ops[receiver]) {
        NewInstance(:final classTag?) ||
        StaticCall(:final classTag?) => _number(classTag),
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
      case _Other(op: final other):
        op = other;
      case null:
        break;
    }
    if (_expression(op) case final expression?) {
      final made = _Fact(_block, v.index, null);
      final places = _places.putIfAbsent(expression, () => _Places(made));
      if (places.last != made) {
        final equal = _here(places.last);
        if (equal != null) {
          final value = ValueId(equal.value);
          if (equal.block == _block || !_isBit(op)) {
            _names[v] = value;
            changed = true;
            return;
          }
          _tests[v] = _tests[value] ?? value;
        }
        places.last = _Fact(_block, v.index, equal);
      }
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
      return n == null ? null : _number(n);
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
      IntAdd() => _highProduct(op),
      IntSubtract() when left != right => switch ((
        _distance(left),
        _distance(right),
      )) {
        ((final x, final m), (final y, final n)) when x == y => _number(m - n),
        _ => null,
      },
      IntSubtract() ||
      IntXor() ||
      IntLess() ||
      IntCarry() ||
      IntBelow() when left == right => _number(0),
      IntLess() => _withoutSigns(op),
      IntMultiply() || IntQuotient() when b == 1 => _Same(left),
      IntMultiply() when a == 1 => _Same(right),
      IntMultiply() || IntAnd() when a == 0 || b == 0 => _number(0),
      IntAnd() when b == -1 || left == right => _Same(left),
      IntAnd() when a == -1 => _Same(right),
      IntAnd() when b == 1 && _isBit(_ops[left]) => _Same(left),
      IntAnd() when a == 1 && _isBit(_ops[right]) => _Same(right),
      IntAnd() when b == _low && _ops[left] is IntOr => _rotated(
        _ops[left],
        masked: true,
      ),
      IntAnd() when b != null => _unsigned(_ops[left], b),
      LanesArithmetic(operation: .and) =>
        _unsignedLanes(_ops[left], _ops[right]) ??
            _unsignedLanes(_ops[right], _ops[left]),
      IntOr() => _rotated(op, masked: false) ?? _lowProduct(op),
      IntModulo() when b == 1 => _number(0),
      // Every int of this size is a double.
      IntDoubleEquals() when a != null && a.abs() <= 1 << 53 => _Other(
        DoubleEquals(right, _added(_bitsOf(a.toDouble()))),
      ),
      DoubleArithmetic(operation: .divide)
          when b != null && _inverse(b) != null =>
        _Other(DoubleArithmetic(.multiply, left, _added(_inverse(b)!))),
      WordEquals() when left == right => _number(1),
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
        (final lower, final upper) => switch (_summed(_ops, lower, upper)) {
          (:final lanes, low: final a, high: final b) => _keyed(
            LanesArithmetic(.xor, .word, lanes, _made(JoinedHalves(a, b))),
          ),
          null => null,
        },
      },
      LanesArithmetic(operation: .xor) => _keyed(op),
      _ => null,
    };
  }

  /// [sum], or if that adds something to a round of a cipher without a key, the
  /// round with that as its key, which it adds last.
  _Other _keyed(LanesArithmetic sum) => switch (_ops[sum.left]) {
    LanesArithmetic(
      operation: final round && (.aesRound || .aesLastRound),
      :final width,
      left: final block,
      right: final key,
    )
        when _isNoLanes(key) =>
      _Other(LanesArithmetic(round, width, block, sum.right)),
    _ => _Other(sum),
  };

  bool _isNoLanes(ValueId v) => switch (_ops[v]) {
    JoinedHalves(:final left, :final right) =>
      _literal(left) == 0 && _literal(right) == 0,
    _ => false,
  };

  _Simpler _moved(ValueId value, int distance) =>
      distance == 0 ? _Same(value) : _Other(IntAdd(value, _added(distance)));

  _Simpler _number(int value) => _Other(IntLiteral(value));

  /// The word [number], which the block has from here on.
  ValueId _added(int number) {
    final literal = ValueId(_next++);
    _definitions[_block]!.add((literal, _ops[literal] = IntLiteral(number)));
    return literal;
  }

  /// What [op] computes, which the block has from here on.
  ValueId _made(MirOp op) {
    final made = ValueId(_next++);
    _define(_definitions[_block]!, made, op);
    return _use(made);
  }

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
      op is WordEquals ||
      op is IntLess ||
      op is IntCarry ||
      op is IntBelow ||
      op is IsNull;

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
    IntBelow() || IntCarry() =>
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
    final kept = BlockTable<List<bool>>();
    for (final b in _body.blocks) {
      if (!b.parameters.every(_isKept)) {
        kept[b.id] = [for (final p in b.parameters) _isKept(p)];
      }
    }
    Transfer renamed(Transfer end) {
      final next = mapTransfer(end, _use);
      if (!next.edges.any((e) => kept[e.block] != null)) return next;
      return next.mapEdges(
        (e) => switch (kept[e.block]) {
          final kept? => Edge(e.block, [
            for (final (i, v) in e.arguments.indexed)
              if (kept[i]) v,
          ]),
          null => e,
        },
      );
    }

    final blocks = _reachable([
      for (final b in _body.blocks)
        if (_definitions[b.id] case final definitions?)
          b.changed(
            parameters: b.parameters.where(_isKept),
            definitions: [
              for (final d in definitions)
                switch (d.$2.withInputs(_use)) {
                  final op when identical(op, d.$2) => d,
                  final op => (d.$1, op),
                },
            ],
            end: renamed(_ends[b.id] ?? b.end),
          ),
    ]);
    return _body.withBlocks(pruneScalars(blocks.toList()));
  }
}

/// A block that a test leads to only if it [holds], or only if not.
final class const _Arm(final BlockId block, final bool holds);
