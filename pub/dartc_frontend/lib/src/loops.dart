part of '../dartc_frontend.dart';

typedef _Paths = List<(OpenBlock, List<ValueId>)>;

/// A statement that a jump can leave, inside [outer]. A jump supplies the
/// values of the [variables] it writes and drops what it bound after
/// [retained]. Its body [repeats] if it or anything around it is a loop.
final class _Breakable(
  final Node node,
  final List<Element> variables,
  final int retained,
  final _Breakable? outer, {
  required bool loop,
  final Set<NameId> labels = const {},
  final List<_Body> bodies = const [],
}) {
  final bool repeats = loop || (outer?.repeats ?? false);
  final int depth = (outer?.depth ?? 0) + 1;
  final _Paths steps = [];
  final _Paths exits = [];

  /// The bodies of a switch that a continue can enter again.
  ({OpenBlock header, List<_Body> bodies})? repeated;
}

/// [Flow analysis](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/flow-analysis.md)
/// knows that a condition made of boolean literals, `!`, `&&` and `||` that
/// is true never fails, so such a loop completes normally only through a
/// break. It evaluates nothing. A condition that also has other operands,
/// such as `f() || true`, keeps an exit edge that never runs.
bool? _literalCondition(Source source, Node node) {
  final left = source.left(node), kind = source.kind(node);
  switch (kind) {
    case .trueLiteral || .falseLiteral:
      return kind == .trueLiteral;
    case .parenthesized:
      return _literalCondition(source, left);
    case .not:
      final value = _literalCondition(source, left);
      return value == null ? null : !value;
    case .both || .either:
      final first = _literalCondition(source, left);
      final second = _literalCondition(source, source.right(node));
      if (first == null || second == null) return null;
      return kind == .both ? first && second : first || second;
    default:
      return null;
  }
}

extension on _Builder {
  /// The value of [node]. A function that returns it can end with the call that
  /// is the last operand.
  _Typed _booleanValue(Node node) {
    final test = _condition(node);
    if (test.answer case final known?) return _flag(known);
    final yes = test.mayHold ? _block() : null;
    final no = test.mayFail ? _block() : null, join = _block(1);
    test.call(yes ?? join, no ?? join, join);
    for (final block in [?yes, ?no]) {
      _current = block;
      final word = _flag(block == yes).word;
      block.end = Jump(Edge(join.id, [word]));
    }
    _current = join;
    return .of(_Value.boolean, join.parameters.single);
  }

  /// [Logical boolean expressions](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16372-L16391)
  /// evaluate the right operand along exactly one edge of the left test.
  _Decision _condition(Node node) {
    final kind = source.kind(node);
    if (kind == .parenthesized) return _condition(source.left(node));
    if (kind == .not) return _condition(source.left(node)).not;
    if (kind == .either || kind == .both) {
      final rightOperand = source.right(node);
      final left = _condition(source.left(node));
      final or = kind == .either;
      if (left.answer case final known?) {
        return known == or ? left : _condition(rightOperand);
      }
      _Typed skip() => _flag(or);
      final writes = _modified(rightOperand);
      if (writes.isNotEmpty) {
        // Materialize the test only when the evaluated and skipped paths
        // carry different local bindings into the continuation.
        _Typed run() => _booleanValue(rightOperand);
        final value = _arms(left, or ? skip : run, or ? run : skip, writes);
        return _decision(value.word);
      }
      final next = _current = _block();
      final right = _normal(() => _condition(rightOperand));
      if (right == null) {
        // Only the short-circuit edge reaches the rest of the expression.
        final skipped = _current = _block();
        left.call(or ? skipped : next, or ? next : skipped);
        return _decision(skip().word);
      }
      return _Decision(
        (yes, no, [join]) {
          left.call(or ? yes : next, or ? next : no);
          right.call(yes, no, join);
        },
        mayHold: or || right.mayHold,
        mayFail: !or || right.mayFail,
      );
    }
    final test = _evaluated(node, model.boolType);
    return _decision(_as(test, _Value.boolean).word);
  }

  _Decision _decision(ValueId value) {
    final test = _current, isGiven = operationOf(value)?.effects.calls ?? true;
    return _Decision(
      (yes, no, [join]) => test.end = join != null && isGiven
          ? Jump(Edge(join.id, [value]))
          : Branch(value, Edge(yes.id), Edge(no.id)),
      answer: _answerOf(value),
      mayHold: !isGiven,
      mayFail: !isGiven,
    );
  }

  // Only locals already in scope can reach a join. A shared variable stays
  // where it is and never becomes a block parameter.
  List<Element> _modified(Node node) => [
    for (final v in closures.plan(declaring).writtenIn(node))
      if (_locals[v] case _Typed(:final kind) when kind is! _Box) v,
  ];

  List<ValueId> _values(List<Element> variables) => [
    for (final v in variables) ..._locals[v]!.lanes,
  ];

  void _enter(OpenBlock block, List<Element> variables, List<ValueId> values) {
    _current = block;
    final kinds = [for (final v in variables) _locals[v]!.kind];
    for (final (i, value) in _typed(kinds, values).indexed) {
      _locals[variables[i]] = value;
    }
  }

  List<ValueId> _joinPaths(List<Element> variables, _Paths paths) {
    if (paths.length == 1) {
      final (block, values) = paths.single;
      _enter(block, variables, values);
      return values;
    }
    final join = _block(paths.first.$2.length);
    for (final (block, args) in paths) {
      block.end = Jump(Edge(join.id, args));
    }
    _enter(join, variables, join.parameters);
    return join.parameters;
  }

  /// Runs one of two parts of [node]. Each gives whether it returned.
  bool _branch(
    Node node,
    Node condition,
    bool Function() then,
    bool Function() other,
  ) {
    final variables = _modified(node);
    final (:enters, :otherwise) = _selects(condition, variables);
    final exits = <(OpenBlock, List<ValueId>)>[
      if (enters && !then()) (_current, _values(variables)),
    ];
    if (otherwise() && !other()) exits.add((_current, _values(variables)));
    if (exits.isEmpty) return true;
    _joinPaths(variables, exits);
    return false;
  }

  /// A break or continue goes to the statement its label names, or else
  /// to the innermost one it can leave.
  bool _leave(Node jump, {required bool breaking}) {
    final label = source.tree.leftName(jump);
    var left = _breakable!;
    while (true) {
      if (label == .none) {
        final kind = source.kind(left.node);
        if (_isLoop(kind) || breaking && kind == .switchStatement) break;
      } else if (left.labels.contains(label)) {
        break;
      } else if (!breaking) {
        if (_memberWith(left.node, label) case final member?) {
          _continueCase(left, member);
          return true;
        }
      }
      left = left.outer ?? (throw const _OutsideSlice());
    }
    _jump(left, breaking: breaking);
    return true;
  }

  static bool _isLoop(Kind kind) => switch (kind) {
    .whileLoop || .doLoop || .forLoop || .forIn || .awaitForIn => true,
    _ => false,
  };

  /// The part of the switch [node] that has [label].
  Node? _memberWith(Node node, NameId label) {
    if (source.kind(node) != .switchStatement) return null;
    final tree = source.tree;
    for (final member in source.all(tree.rightPlace(node))) {
      for (final head in source.all(tree.leftPlace(member))) {
        if (tree.kind(head) == .label && tree.leftName(head) == label) {
          return member;
        }
      }
    }
    return null;
  }

  void _jump(_Breakable left, {required bool breaking}) {
    if (_finally case final scope? when left.depth <= scope.depth) {
      return _leaveTry(scope, (left, breaking), (_) {
        _jump(left, breaking: breaking);
      });
    }
    _lastUses(left.retained);
    final paths = breaking ? left.exits : left.steps;
    paths.add((_current, _values(left.variables)));
  }

  /// A continue can name a case of a switch around it.
  void _continueCase(_Breakable left, Node target) {
    if (_finally case final scope? when left.depth <= scope.depth) {
      return _leaveTry(scope, (
        left,
        target,
      ), (_) => _continueCase(left, target));
    }
    _lastUses(left.retained);
    final values = _values(left.variables);
    bool named(_Body body) => body.member == target;
    if (left.repeated case (:final header, :final bodies)) {
      final index = _literal(bodies.indexWhere(named));
      _current.end = Jump(Edge(header.id, [...values, index]));
    } else {
      final body = left.bodies.firstWhere(named);
      body.entries.add((_current, values, const {}));
    }
  }

  /// A labelled loop is itself the target of its label. A break can also
  /// leave any other labelled statement.
  bool _labeled(Node statement) {
    var inner = statement;
    final labels = <NameId>{};
    while (source.kind(inner) == .labeled) {
      labels.add(source.tree.leftName(inner));
      inner = source.right(inner);
    }
    _labels[inner] = labels;
    if (_isLoop(source.kind(inner)) || source.kind(inner) == .switchStatement) {
      return _statement(inner);
    }
    final variables = _modified(inner);
    final (:left, :returns) = _inside(
      inner,
      variables,
      () => _statement(inner),
      loop: false,
    );
    if (!returns) left.exits.add((_current, _values(variables)));
    if (left.exits.isEmpty) return true;
    _joinPaths(variables, left.exits);
    return false;
  }

  /// Builds [body] where jumps can leave [node].
  ({_Breakable left, bool returns}) _inside(
    Node node,
    List<Element> variables,
    bool Function() body, {
    required bool loop,
  }) {
    final outer = _breakable;
    final left = _breakable = _Breakable(
      node,
      variables,
      _bindings,
      outer,
      loop: loop,
      labels: _labels[node] ?? const {},
    );
    // Nothing can be what an iterable of an excluded kind gives.
    final returns = _normal(body) ?? true;
    _breakable = outer;
    return (left: left, returns: returns);
  }

  bool _for(Node node, bool Function() body) {
    final tree = source.tree;
    if (source.kind(node) != .forLoop) return _forEach(node, body);
    final retained = _bindings, outside = _locals.length;
    final parts = tree.leftPlace(node), first = tree.nodeAt(parts, 0);
    final condition = tree.nodeAt(parts, 1);
    switch (source.kind(first)) {
      case .none:
        break;
      case .variables:
        if (tree.modifiersAt(tree.leftPlace(first), 0).has(.late)) {
          throw const _OutsideSlice();
        }
        _declare(first);
      case .declareFinal || .declareVar:
        _destructure(source.left(first), source.right(first));
      default:
        _expression(first);
    }
    final returns = _loop(
      node,
      body,
      () => _untilFalse(condition),
      updates: source.all(tree.placeAt(parts, 2)),
      fresh: [
        for (final MapEntry(:key, :value) in _locals.entries.skip(outside))
          if (value.kind is _Box) key,
      ],
    );
    if (!returns) _lastUses(retained);
    _retained?.length = retained;
    return returns;
  }

  /// Without a test only a break leaves the loop.
  _Decision? _untilFalse(Node condition) =>
      condition.isNone || _literalCondition(source, condition) == true
      ? null
      : _condition(condition);

  // §Loops. A back edge supplies fresh values to the next iteration.
  // Updates belong after both fallthrough and an unlabelled continue, as
  // does the test of a do loop. They see new variables in place of the
  // [fresh] ones, which a closure may have captured. The [hidden] ones are
  // not in the source.
  // [For loops](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L18478-L18510)
  bool _loop(
    Node node,
    bool Function() body,
    _Decision? Function() condition, {
    List<Node> updates = const [],
    List<Element> fresh = const [],
    List<Element> hidden = const [],
    bool testsFirst = true,
  }) {
    final variables = [..._modified(node), ...fresh, ...hidden];
    final initial = _values(variables);
    final header = _block(initial.length);
    _current.end = Jump(Edge(header.id, initial));
    _enter(header, variables, header.parameters);
    (_Decision, OpenBlock, List<ValueId>)? test() {
      final decision = condition();
      if (decision == null) return null;
      final values = _values(variables);
      return (decision, _current = _block(), values);
    }

    var tested = testsFirst ? test() : null;
    final (left: loop, :returns) = _inside(node, variables, body, loop: true);
    if (!returns) loop.steps.add((_current, _values(variables)));
    if (loop.steps.isNotEmpty) {
      _joinPaths(variables, loop.steps);
      _normal(() {
        for (final v in fresh) {
          _locals[v] = _boxed(_loadLocal(v));
        }
        for (final update in updates) {
          _expression(update);
        }
        if (!testsFirst) tested = test();
        _current.end = Jump(Edge(header.id, _values(variables)));
      });
    }
    if (tested case (final decision, final next, final values)) {
      final exit = _block();
      decision.call(next, exit);
      loop.exits.add((exit, values));
    }
    if (loop.exits.isEmpty) return true;
    _joinPaths(variables, loop.exits);
    return false;
  }
}
