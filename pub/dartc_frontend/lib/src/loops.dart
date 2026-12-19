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
    final tested = _values(variables);
    final body = _block();
    _current = body;
    final outer = _iteration;
    final loop = _iteration = _Iteration(variables, _retained?.length ?? 0);
    if (!_statement(statement.body)) {
      loop.steps.add((_current, _values(variables)));
    }
    _iteration = outer;
    if (loop.steps.isNotEmpty) {
      _joinPaths(variables, loop.steps);
      final next = _normal(() {
        for (final update in parts.updaters) {
          _expression(update);
        }
        return _values(variables);
      });
      if (next != null) _current.end = Jump(Edge(header.id, next));
    }
    final exit = _block();
    test(body, exit);
    _enter(exit, variables, tested);
  }
}
