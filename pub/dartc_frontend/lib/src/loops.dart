part of '../dartc_frontend.dart';

typedef _Paths = List<(OpenBlock, List<ValueId>)>;

/// A statement that a jump can leave, inside [outer]. A jump supplies the
/// values of the [variables] it writes and drops what it bound after
/// [retained]. Its body [repeats] if it or anything around it is a loop.
final class _Breakable(
  final AstNode node,
  final List<Element> variables,
  final int retained,
  final _Breakable? outer, {
  required bool loop,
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
bool? _literalCondition(Expression node) => switch (node) {
  BooleanLiteral(:final value) => value,
  ParenthesizedExpression(:final expression) => _literalCondition(expression),
  PrefixExpression(:final operator, :final operand)
      when operator.lexeme == '!' =>
    switch (_literalCondition(operand)) {
      final value? => !value,
      null => null,
    },
  BinaryExpression(:final operator, :final leftOperand, :final rightOperand)
      when operator.lexeme == '&&' || operator.lexeme == '||' =>
    switch ((_literalCondition(leftOperand), _literalCondition(rightOperand))) {
      (final left?, final right?) =>
        operator.lexeme == '&&' ? left && right : left || right,
      _ => null,
    },
  _ => null,
};

extension on _Builder {
  _Typed _booleanValue(Expression node) =>
      _arms(_condition(node), () => _flag(true), () => _flag(false));

  /// [Logical boolean expressions](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16372-L16391)
  /// evaluate the right operand along exactly one edge of the left test.
  _Decision _condition(Expression node) {
    if (node is ParenthesizedExpression) return _condition(node.expression);
    if (node case PrefixExpression(:final operand, :final operator)
        when operator.lexeme == '!') {
      return _condition(operand).not;
    }
    if (node
        case BinaryExpression(
          :final leftOperand,
          :final rightOperand,
          :final operator,
        )
        when operator.lexeme == '||' || operator.lexeme == '&&') {
      final left = _condition(leftOperand);
      final or = operator.lexeme == '||';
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
      return _Decision((yes, no) {
        left.call(or ? yes : next, or ? next : no);
        right.call(yes, no);
      });
    }
    final test = _evaluated(node, library.typeProvider.boolType);
    return _decision(_as(test, _Value.boolean).word);
  }

  _Decision _decision(ValueId value) {
    final test = _current;
    return _Decision(
      (yes, no) => test.end = Branch(value, Edge(yes.id), Edge(no.id)),
      _answerOf(value),
    );
  }

  // Only locals already in scope can reach a join. A shared variable stays
  // where it is and never becomes a block parameter.
  List<Element> _modified(AstNode node) => [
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
    AstNode node,
    Expression condition,
    CaseClause? clause,
    bool Function() then,
    bool Function() other,
  ) {
    final variables = _modified(node);
    final (:enters, :otherwise) = _selects(condition, clause, variables);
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
  bool _leave(AstNode? target, {required bool breaking}) {
    if (target is SwitchMember) {
      _continueCase(target);
      return true;
    }
    final node = target is LabeledStatement ? target.unlabeled : target;
    var left = _breakable;
    while (left != null && left.node != node) {
      left = left.outer;
    }
    if (left == null) throw const _OutsideSlice();
    _jump(left, breaking: breaking);
    return true;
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
  void _continueCase(SwitchMember target) {
    var left = _breakable!;
    while (left.node != target.parent) {
      left = left.outer!;
    }
    if (_finally case final scope? when left.depth <= scope.depth) {
      return _leaveTry(scope, target, (_) => _continueCase(target));
    }
    _lastUses(left.retained);
    final values = _values(left.variables);
    bool named(_Body body) => body.members.contains(target);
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
  bool _labeled(LabeledStatement statement) {
    final inner = statement.unlabeled;
    if (inner is ForStatement ||
        inner is WhileStatement ||
        inner is DoStatement) {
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
    AstNode node,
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
    );
    // Nothing can be what an iterable of an excluded kind gives.
    final returns = _normal(body) ?? true;
    _breakable = outer;
    return (left: left, returns: returns);
  }

  bool _for(AstNode node, ForLoopParts parts, bool Function() body) {
    if (parts is ForEachParts) return _forEach(node, parts, body);
    final retained = _bindings, outside = _locals.length;
    switch (parts as ForParts) {
      case ForPartsWithDeclarations(:final variables):
        if (variables.isLate) throw const _OutsideSlice();
        _declare(variables);
      case ForPartsWithPattern(:final variables):
        _destructure(variables.pattern, variables.expression);
      case ForPartsWithExpression(:final initialization):
        if (initialization != null) _expression(initialization);
    }
    final returns = _loop(
      node,
      body,
      () => _untilFalse(parts.condition),
      updates: parts.updaters,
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
  _Decision? _untilFalse(Expression? condition) =>
      condition == null || _literalCondition(condition) == true
      ? null
      : _condition(condition);

  // §Loops. A back edge supplies fresh values to the next iteration.
  // Updates belong after both fallthrough and an unlabelled continue, as
  // does the test of a do loop. They see new variables in place of the
  // [fresh] ones, which a closure may have captured. The [hidden] ones are
  // not in the source.
  // [For loops](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L18478-L18510)
  bool _loop(
    AstNode node,
    bool Function() body,
    _Decision? Function() condition, {
    List<Expression> updates = const [],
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
