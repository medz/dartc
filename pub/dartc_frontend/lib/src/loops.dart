part of '../dartc_frontend.dart';

final class _Iteration(final List<Element> variables, final int retained) {
  final steps = <(_Block, List<ValueId>)>[];
}

extension on _Builder {
  ValueId _booleanValue(Expression node) => _arms(
    _condition(node),
    () => _define(IntLiteral(1)),
    () => _define(IntLiteral(0)),
  );

  // Defer only the destinations. A logical expression evaluates its
  // right side along exactly one edge of the left test.
  _Decision _condition(Expression node) {
    if (_valueType(node.staticType) != .boolean) throw const _OutsideSlice();
    if (node is ParenthesizedExpression) return _condition(node.expression);
    if (node
        case BinaryExpression(
          :final leftOperand,
          :final rightOperand,
          :final operator,
        )
        when operator.lexeme == '||' || operator.lexeme == '&&') {
      final left = _condition(leftOperand);
      final next = _current = _block();
      final right = _condition(rightOperand);
      final or = operator.lexeme == '||';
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
  List<Element> _modified(Statement statement) => [
    for (final MapEntry(:key, :value) in closures.plan(element).writes.entries)
      if (_locals.containsKey(key) &&
          !_cells.containsKey(key) &&
          value.any((i) => statement.offset <= i && i < statement.end))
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

  // Assignment in statement position needs only the new binding.
  void _effect(Expression expression) {
    if (expression is! CompoundAssignmentExpression ||
        expression.writeElement is! LocalElement) {
      _expression(expression);
      return;
    }
    final v = expression.writeElement!;
    if (_cells.containsKey(v)) {
      _expression(expression);
      return;
    }
    if (_inspects &&
        _representable(_kinds[v]) &&
        v is VariableElement &&
        expression is AssignmentExpression &&
        expression.operator.lexeme == '=') {
      _assignLocal(v, expression.rightHandSide);
      return;
    }
    if (_kinds[v] case final _Instances domain
        when v is VariableElement &&
            expression is AssignmentExpression &&
            expression.operator.lexeme == '=') {
      final source = expression.rightHandSide;
      final actual = _kind(source);
      if (actual == null ||
          !_assignable(v.type, actual) ||
          _joinKinds(domain, actual) != domain) {
        throw const _OutsideSlice();
      }
      final replacement = _expression(source);
      // The old reference remains bound throughout the right-hand side.
      if (_retained?.contains(v) ?? false) _define(KeepAlive(_locals[v]!));
      _locals[v] = replacement;
      return;
    }
    if (v is! VariableElement || !_int(v.type) || _kinds[v] != _Value.integer) {
      throw const _OutsideSlice();
    }
    final (op, rhs) = switch (expression) {
      AssignmentExpression(:final operator, :final rightHandSide)
          when _int(rightHandSide.staticType) =>
        (operator.lexeme, _expression(rightHandSide)),
      PrefixExpression(:final operator) || PostfixExpression(:final operator) =>
        (operator.lexeme, _define(IntLiteral(1))),
      _ => throw const _OutsideSlice(),
    };
    _locals[v] = switch (op) {
      '=' => rhs,
      '++' || '+=' => _define(IntAdd(_locals[v]!, rhs)),
      '--' || '-=' => _define(IntSubtract(_locals[v]!, rhs)),
      '*=' || '&=' => _integerOp(op[0], _locals[v]!, rhs),
      _ => throw const _OutsideSlice(),
    };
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
    if (noReturns) {
      _enter(yesExit, variables, after);
    } else {
      final join = _block(variables.length);
      yesExit.end = Jump(Edge(join.id, after));
      _current.end = Jump(Edge(join.id, _values(variables)));
      _enter(join, variables, join.parameters);
    }
    return false;
  }

  // §For Loop. A back edge supplies fresh values to the next test.
  // The update belongs after both fallthrough and an unlabelled continue.
  void _for(ForStatement statement, ForPartsWithDeclarations parts) {
    final condition = parts.condition;
    if (parts.variables.isLate || condition == null) {
      throw const _OutsideSlice();
    }
    for (final v in parts.variables.variables) {
      final e = v.declaredFragment!.element;
      if (!_int(e.type) || _cells.containsKey(e)) throw const _OutsideSlice();
    }
    _declare(parts.variables);
    final variables = _modified(statement);
    final header = _block(variables.length);
    _current.end = Jump(Edge(header.id, _values(variables)));
    _enter(header, variables, header.parameters);
    final test = _condition(condition);
    final body = _block();
    _current = body;
    final outer = _iteration;
    final loop = _iteration = _Iteration(variables, _retained?.length ?? 0);
    if (!_statement(statement.body)) {
      loop.steps.add((_current, _values(variables)));
    }
    _iteration = outer;
    if (loop.steps.isNotEmpty) {
      if (loop.steps.length == 1) {
        final (block, values) = loop.steps.single;
        _enter(block, variables, values);
      } else {
        final update = _block(variables.length);
        for (final (block, args) in loop.steps) {
          block.end = Jump(Edge(update.id, args));
        }
        _enter(update, variables, update.parameters);
      }
      for (final update in parts.updaters) {
        _effect(update);
      }
      _current.end = Jump(Edge(header.id, _values(variables)));
    }
    final exit = _block();
    test(body, exit);
    _enter(exit, variables, header.parameters);
  }
}
