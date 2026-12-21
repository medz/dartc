part of '../dartc_frontend.dart';

/// A statement that a break or a continue can leave. The [variables] are
/// the bindings in scope at [node] that it writes. A jump supplies their
/// values and keeps alive the bindings opened after [retained].
final class _Exits(
  final Statement node,
  final List<Element> variables,
  final int retained, {
  final bool loop = true,
}) {
  /// Normal completion of the body and each continue.
  final continues = <(_Block, List<ValueId>)>[];
  final breaks = <(_Block, List<ValueId>)>[];
}

/// [Flow analysis](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/flow-analysis.md)
/// knows that a condition made of boolean literals, `!`, `&&` and `||` that
/// is true never fails, so such a loop completes normally only through a
/// break. It evaluates nothing. A condition that also has other operands,
/// such as `f() || true`, keeps an exit edge that never runs.
bool _always(Expression? condition) =>
    condition == null || _literalCondition(condition) == true;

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
  ValueId _booleanValue(Expression node) => _arms(
    _condition(node),
    () => _define(IntLiteral(1)),
    () => _define(IntLiteral(0)),
  );

  /// [Logical boolean expressions](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16372-L16391)
  /// evaluate the right operand along exactly one edge of the left test.
  _Decision _condition(Expression node) {
    if (_valueType(node.staticType) != .boolean) {
      if (_neverCompletes(node)) _expression(node);
      throw const _OutsideSlice();
    }
    if (node is ParenthesizedExpression) return _condition(node.expression);
    if (node
        case BinaryExpression(
          :final leftOperand,
          :final rightOperand,
          :final operator,
        )
        when operator.lexeme == '||' || operator.lexeme == '&&') {
      final left = _condition(leftOperand);
      final or = operator.lexeme == '||';
      ValueId skip() => _define(IntLiteral(or ? 1 : 0));
      final writes = _modified(rightOperand);
      if (writes.isNotEmpty) {
        // Materialize the test only when the evaluated and skipped paths
        // carry different local bindings into the continuation.
        ValueId run() => _booleanValue(rightOperand);
        return _decision(_arms(left, or ? skip : run, or ? run : skip, writes));
      }
      final next = _current = _block();
      final right = _normal(() => _condition(rightOperand));
      if (right == null) {
        // Only the short-circuit edge reaches the rest of the expression.
        final skipped = _current = _block();
        left(or ? skipped : next, or ? next : skipped);
        return _decision(skip());
      }
      return (yes, no) {
        left(or ? yes : next, or ? next : no);
        right(yes, no);
      };
    }
    return _decision(_expression(node));
  }

  _Decision _decision(ValueId value) {
    final test = _current;
    return (yes, no) => test.end = Branch(value, Edge(yes.id), Edge(no.id));
  }

  // Only locals already in scope can reach a join. Captured writes use
  // the enclosing activation's cells and never become block parameters.
  List<Element> _modified(AstNode node) => [
    for (final MapEntry(:key, :value) in closures.plan(element).writes.entries)
      if (_locals.containsKey(key) &&
          !_cells.containsKey(key) &&
          value.any((i) => node.offset <= i && i < node.end))
        key,
  ];

  List<ValueId> _values(List<Element> variables) => [
    for (final v in variables) _locals[v]!,
  ];

  void _enter(_Block block, List<Element> variables, List<ValueId> values) {
    _current = block;
    for (final (i, v) in variables.indexed) {
      _locals[v] = values[i];
    }
  }

  List<ValueId> _joinPaths(
    List<Element> variables,
    List<(_Block, List<ValueId>)> paths,
  ) {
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

  ValueId _choose(
    ValueId test,
    ValueId Function() whenTrue,
    ValueId Function() whenFalse, [
    List<Element> variables = const [],
  ]) => _arms(_decision(test), whenTrue, whenFalse, variables);

  ValueId _arms(
    _Decision test,
    ValueId Function() whenTrue,
    ValueId Function() whenFalse, [
    List<Element> variables = const [],
  ]) {
    final yes = _block(), no = _block();
    test(yes, no);
    final before = _values(variables);
    _current = yes;
    final a = _normal(whenTrue), yesExit = _current;
    final after = _values(variables);
    _enter(no, variables, before);
    final b = _normal(whenFalse);
    if (a == null && b == null) throw const _Abrupt();
    return _joinPaths(variables, [
      if (a != null) (yesExit, [...after, a]),
      if (b != null) (_current, [..._values(variables), b]),
    ]).last;
  }

  bool _if(IfStatement statement) {
    final test = _condition(statement.expression);
    final yes = _block(), no = _block();
    test(yes, no);
    final variables = _modified(statement);
    final before = _values(variables);
    _current = yes;
    final yesReturns = _statement(statement.thenStatement), yesExit = _current;
    final after = _values(variables);
    _enter(no, variables, before);
    final otherwise = statement.elseStatement;
    final noReturns = otherwise != null && _statement(otherwise);
    if (yesReturns) return noReturns;
    _joinPaths(variables, [
      (yesExit, after),
      if (!noReturns) (_current, _values(variables)),
    ]);
    return false;
  }

  _Exits _loop(Statement node, List<Element> variables) =>
      _Exits(node, variables, _retained?.length ?? 0);

  /// Builds [body] inside [loop], which collects its normal completion.
  void _loopBody(_Exits loop, Statement body) {
    _targets.add(loop);
    try {
      if (!_statement(body)) {
        loop.continues.add((_current, _values(loop.variables)));
      }
    } finally {
      _targets.removeLast();
    }
  }

  /// Whether [target] does not complete normally once its breaks join the
  /// path that [completes] leaves in [_current].
  bool _rejoin(_Exits target, bool completes) {
    if (target.breaks.isEmpty) return !completes;
    _joinPaths(target.variables, [
      if (completes) (_current, _values(target.variables)),
      ...target.breaks,
    ]);
    return false;
  }

  /// [Break](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19552-L19579)
  /// and [continue](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19582-L19613)
  /// leave the statement that the analyzer resolved. Only targets being
  /// built here can receive the jump.
  bool _jump(AstNode? node, {required bool breaking}) {
    final to = node is LabeledStatement ? node.unlabeled : node;
    final target = _targets.lastWhere(
      (t) => t.node == to,
      orElse: () => throw const _OutsideSlice(),
    );
    if (!breaking && !target.loop) throw const _OutsideSlice();
    _lastUses(target.retained);
    (breaking ? target.breaks : target.continues).add((
      _current,
      _values(target.variables),
    ));
    return true;
  }

  /// A [label](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19512-L19549)
  /// on a loop names the loop itself, so a break or continue to it acts
  /// as one without a label. Any other labeled statement is a target only
  /// for a break.
  bool _labeled(LabeledStatement statement) {
    final inner = statement.unlabeled;
    if (inner is WhileStatement ||
        inner is DoStatement ||
        inner is ForStatement) {
      return _statement(inner);
    }
    final target = _Exits(
      inner,
      _modified(inner),
      _retained?.length ?? 0,
      loop: false,
    );
    _targets.add(target);
    final bool exits;
    try {
      exits = _statement(inner);
    } finally {
      _targets.removeLast();
    }
    return _rejoin(target, !exits);
  }

  /// [While](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L18696-L18738).
  /// The header receives the bindings the body writes, from the
  /// entry and from each continue, and tests them.
  bool _while(WhileStatement statement) {
    final variables = _modified(statement);
    final header = _block(variables.length);
    _current.end = Jump(Edge(header.id, _values(variables)));
    _enter(header, variables, header.parameters);
    final condition = statement.condition;
    final test = _always(condition) ? null : _condition(condition);
    final tested = _values(variables);
    final body = _block();
    if (test == null) _current.end = Jump(Edge(body.id));
    final loop = _loop(statement, variables);
    _current = body;
    _loopBody(loop, statement.body);
    for (final (block, values) in loop.continues) {
      block.end = Jump(Edge(header.id, values));
    }
    if (test != null) {
      final exit = _block();
      test(body, exit);
      _enter(exit, variables, tested);
    }
    return _rejoin(loop, test != null);
  }

  /// [Do](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L18740-L18773).
  /// The test follows the body's normal completion and each continue.
  bool _do(DoStatement statement) {
    final variables = _modified(statement);
    final top = _block(variables.length);
    _current.end = Jump(Edge(top.id, _values(variables)));
    _enter(top, variables, top.parameters);
    final loop = _loop(statement, variables);
    _loopBody(loop, statement.body);
    var completes = false;
    if (loop.continues.isNotEmpty) {
      _joinPaths(variables, loop.continues);
      final condition = statement.condition;
      if (_always(condition)) {
        _current.end = Jump(Edge(top.id, _values(variables)));
      } else if (_normal(() => (_condition(condition), _values(variables)))
          case (final test, final tested)?) {
        final again = _block(), exit = _block();
        test(again, exit);
        again.end = Jump(Edge(top.id, tested));
        _enter(exit, variables, tested);
        completes = true;
      }
    }
    return _rejoin(loop, completes);
  }

  // §For Loop. A back edge supplies fresh values to the next test.
  // The update belongs after both fallthrough and continue.
  bool _for(ForStatement statement, ForPartsWithDeclarations parts) {
    final condition = parts.condition;
    if (parts.variables.isLate) throw const _OutsideSlice();
    for (final v in parts.variables.variables) {
      final e = v.declaredFragment!.element;
      if (!_int(e.type) || _cells.containsKey(e)) throw const _OutsideSlice();
    }
    _declare(parts.variables);
    final variables = _modified(statement);
    final header = _block(variables.length);
    _current.end = Jump(Edge(header.id, _values(variables)));
    _enter(header, variables, header.parameters);
    final test = _always(condition) ? null : _condition(condition!);
    final tested = _values(variables);
    final body = _block();
    if (test == null) _current.end = Jump(Edge(body.id));
    _current = body;
    final loop = _loop(statement, variables);
    _loopBody(loop, statement.body);
    if (loop.continues.isNotEmpty) {
      _joinPaths(variables, loop.continues);
      final next = _normal(() {
        for (final update in parts.updaters) {
          _expression(update);
        }
        return _values(variables);
      });
      if (next != null) _current.end = Jump(Edge(header.id, next));
    }
    if (test != null) {
      final exit = _block();
      test(body, exit);
      _enter(exit, variables, tested);
    }
    return _rejoin(loop, test != null);
  }
}
