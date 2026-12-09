part of '../dartc_frontend.dart';

bool _recordType(DartType? type) =>
    type is RecordType && type.nullabilitySuffix == .none;

final class _Block(final BlockId id, final List<ValueId> parameters) {
  final definitions = <(ValueId, MirOp)>[];
  late Transfer end;
}

final class _Builder(
  final ExecutableElement element,
  final bool executable,
  final _Request request,
  final _Objects objects,
) {
  bool get _void =>
      element is ConstructorElement || element.returnType is VoidType;
  final _locals = <Element, ValueId>{};
  final _kinds = <Element, _Kind>{};
  late final _Instances _receiverKind;
  late final ValueId _this;
  final _blocks = <_Block>[];
  late _Block _current;
  var _nextValue = 0;
  bool guarded = false;

  _Block _block([int parameters = 0]) {
    final block = _Block(BlockId(_blocks.length), [
      for (var i = 0; i < parameters; i++) ValueId(_nextValue++),
    ]);
    _blocks.add(block);
    return block;
  }

  MirFunction build(
    FunctionBody body,
    Declaration declaration,
    List<_Kind> types,
  ) {
    _parameters(types);
    switch (body) {
      case ExpressionFunctionBody(:final expression):
        if (_void) {
          _expression(expression);
          _finishVoid();
        } else {
          _return(expression);
        }
      case BlockFunctionBody(:final block):
        if (!_statement(block)) {
          if (!_void) throw const _OutsideSlice();
          _finishVoid();
        }
      default:
        throw const _OutsideSlice();
    }
    return _finish(declaration);
  }

  void _parameters(List<_Kind> types) {
    _current = _block(types.length);
    final offset = _hasReceiver(element) ? 1 : 0;
    if (offset != 0) {
      _receiverKind = types.first as _Instances;
      _this = _current.parameters.first;
    }
    for (final (i, p) in element.formalParameters.indexed) {
      _locals[p] = _current.parameters[i + offset];
      _kinds[p] = types[i + offset];
    }
  }

  MirFunction _finish(Declaration declaration) => MirFunction(declaration, [
    for (final block in _blocks)
      BasicBlock(block.id, block.parameters, block.definitions, block.end),
  ], signature: _callSignature(element));

  void _return(Expression expression) {
    if (_kind(expression) != _resultKind(element)) {
      throw const _OutsideSlice();
    }
    final value = _expression(expression);
    _current.end = Return(value);
  }

  void _finishVoid() => _current.end = Return(_define(NullLiteral()));

  /// Whether every path through [statement] returned.
  bool _statement(Statement statement) {
    switch (statement) {
      case TryStatement(:final body, finallyBlock: null, :final catchClauses)
          when catchClauses.isNotEmpty:
        // Keep this candidate only when its entire call graph proves that
        // execution cannot reach a handler. A finally body always runs.
        guarded = true;
        return _statement(body);
      case Block(:final statements):
        return statements.any(_statement);
      case VariableDeclarationStatement(:final variables)
          when !variables.isLate:
        for (final variable in variables.variables) {
          final element = variable.declaredFragment!.element;
          final init = variable.initializer;
          if (init == null) throw const _OutsideSlice();
          final kind = _kind(init);
          if (kind == null || !_assignable(element.type, kind)) {
            throw const _OutsideSlice();
          }
          _locals[element] = _expression(init);
          _kinds[element] = kind;
        }
        return false;
      case ReturnStatement(expression: final value?):
        if (_void) throw const _OutsideSlice();
        _return(value);
        return true;
      case ReturnStatement() when _void:
        _finishVoid();
        return true;
      case ExpressionStatement(:final expression):
        _expression(expression);
        return false;
      case IfStatement(
        caseClause: null,
        :final expression,
        :final thenStatement,
        :final elseStatement,
      ):
        return _if(expression, thenStatement, elseStatement);
      default:
        throw const _OutsideSlice();
    }
  }

  bool _if(Expression condition, Statement then, Statement? otherwise) {
    final test = _condition(condition);
    final yes = _block(), no = _block();
    _current.end = Branch(test, Edge(yes.id), Edge(no.id));
    _current = yes;
    final yesReturns = _statement(then), yesExit = _current;
    _current = no;
    final noReturns = otherwise != null && _statement(otherwise);
    if (yesReturns) return noReturns;
    if (noReturns) {
      _current = yesExit;
    } else {
      final join = _block();
      yesExit.end = Jump(Edge(join.id));
      _current.end = Jump(Edge(join.id));
      _current = join;
    }
    return false;
  }

  ValueId _define(MirOp operation) {
    final id = ValueId(_nextValue++);
    _current.definitions.add((id, operation));
    return id;
  }

  ValueId _condition(Expression node) {
    if (_valueType(node.staticType) != .boolean) throw const _OutsideSlice();
    return _expression(node);
  }

  _Kind? _kind(Expression node) => switch (node) {
    SimpleIdentifier(:final element) when _kinds.containsKey(element) =>
      _kinds[element],
    ParenthesizedExpression(:final expression) => _kind(expression),
    ThisExpression() || SuperExpression() => _receiverKind,
    InstanceCreationExpression() => _instanceKind(node),
    ConditionalExpression(:final thenExpression, :final elseExpression) =>
      _joinKinds(_kind(thenExpression), _kind(elseExpression)),
    _ => switch (_valueType(node.staticType)) {
      _Value.dynamicValue => _dynamicKind(node),
      final value => value,
    },
  };

  bool _assignable(DartType type, _Kind actual) {
    final formal = _valueType(type);
    if (formal == actual) return true;
    if (formal == _Value.dynamicValue) {
      return actual is _Instances ||
          actual is _Invocation ||
          const {
            _Value.integer,
            _Value.boolean,
            _Value.symbol,
            _Value.nullValue,
          }.contains(actual);
    }
    if (formal == _Value.instance && actual is _Instances) {
      final bound = (type as InterfaceType).element;
      return actual.classes.every(
        (c) =>
            c.element == bound ||
            c.element.allSupertypes.any((s) => s.element == bound),
      );
    }
    if (actual == _Value.nullValue && type.nullabilitySuffix == .none) {
      return false;
    }
    return switch (formal) {
      _Value.invocation => actual is _Invocation,
      _Value.object =>
        actual is _Instances ||
            actual is _Invocation ||
            const {
              _Value.integer,
              _Value.string,
              _Value.boolean,
              _Value.nullValue,
            }.contains(actual),
      _Value.callback => actual == _Value.nullValue,
      _ => false,
    };
  }

  ValueId _constructRecord(RecordLiteral literal) {
    final type = literal.staticType as RecordType;
    final positional = <ValueId>[], named = <String, ValueId>{};
    for (final field in literal.fields) {
      final value = _expression(field.fieldExpression);
      if (field is RecordLiteralNamedField) {
        named[field.name.lexeme] = value;
      } else {
        positional.add(value);
      }
    }
    return _define(
      ConstructRecord([
        ...positional,
        for (final field in type.namedFields) named[field.name]!,
      ]),
    );
  }

  ValueId _projectRecord(Expression target, String name) {
    final type = target.staticType as RecordType;
    final count = type.positionalFields.length;
    if (name.startsWith(r'$')) {
      final n = int.tryParse(name.substring(1));
      if (n != null && n > 0 && n <= count && name == '\$$n') {
        return _define(ProjectRecord(_expression(target), n - 1));
      }
    }
    // The resolved record type keeps its named fields in name order.
    final fields = type.namedFields;
    var lo = 0, hi = fields.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      final order = fields[mid].name.compareTo(name);
      if (order == 0) {
        return _define(ProjectRecord(_expression(target), count + mid));
      }
      if (order < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    throw const _OutsideSlice();
  }

  ValueId _expression(Expression node) => switch (node) {
    RecordLiteral() when _recordWidth(node.staticType) != 0 => _constructRecord(
      node,
    ),
    PrefixedIdentifier(:final prefix, :final identifier)
        when _recordType(prefix.staticType) =>
      _projectRecord(prefix, identifier.name),
    PropertyAccess(
      target: final target?,
      :final propertyName,
      isNullAware: false,
    )
        when _recordType(target.staticType) =>
      _projectRecord(target, propertyName.name),
    PrefixedIdentifier(:final prefix, :final identifier)
        when _listLength(prefix, identifier) =>
      _define(ListLength(_expression(prefix))),
    PropertyAccess(target: final target?, :final propertyName)
        when _listLength(target, propertyName) =>
      _define(ListLength(_expression(target))),
    SimpleIdentifier(:final element) when _locals.containsKey(element) =>
      _locals[element]!,
    SimpleIdentifier(element: final GetterElement get) ||
    PrefixedIdentifier(
      identifier: SimpleIdentifier(element: final GetterElement get),
    ) when get.enclosingElement is LibraryElement && _directBinding(node) =>
      _read(get),
    AssignmentExpression(:final leftHandSide, :final rightHandSide)
        when _directBinding(leftHandSide) && _binding(node.writeElement) =>
      _update(node, node.operator.lexeme, rhs: rightHandSide),
    PrefixExpression(:final operand, :final operator) ||
    PostfixExpression(:final operand, :final operator)
        when node is CompoundAssignmentExpression &&
            _directBinding(operand) &&
            _binding(node.writeElement) =>
      _update(node, operator.lexeme, postfix: node is PostfixExpression),
    IntegerLiteral(value: final value?) when _int(node.staticType) => _define(
      IntLiteral(value),
    ),
    PrefixExpression(:final operator, operand: final IntegerLiteral literal)
        when operator.lexeme == '-' && _int(node.staticType) =>
      _negatedLiteral(literal),
    ParenthesizedExpression(:final expression) => _expression(expression),
    BinaryExpression(:final leftOperand, :final rightOperand)
        when _int(leftOperand.staticType) &&
            _int(rightOperand.staticType) &&
            node.element?.library.isDartCore == true =>
      _binary(node),
    ConditionalExpression()
        when _int(node.staticType) || _kind(node) is _Instances =>
      _conditional(node),
    MethodInvocation(
      :final realTarget,
      typeArguments: null,
      methodName: SimpleIdentifier(
        element: final TopLevelFunctionElement target,
      ),
    )
        when _directReceiver(realTarget) =>
      _call(target, node.argumentList),
    SimpleIdentifier(element: final TopLevelFunctionElement target)
        when _signature(target, executable) &&
            (_valueType(node.staticType) == .recordCallback ||
                executable && _valueType(node.staticType) == .callback) =>
      _define(
        FunctionReference(
          request(target, [_valueType(target.formalParameters.single.type)!]),
        ),
      ),
    FunctionExpressionInvocation(:final function, :final argumentList)
        when _kind(function) == _Value.recordCallback ||
            executable && _kind(function) == _Value.callback =>
      _define(
        Invoke(
          _expression(function),
          argumentList.arguments.map((e) => _expression(e as Expression)),
        ),
      ),
    _ => _objectExpression(node),
  };

  // A deferred prefix needs a load check before argument evaluation.
  bool _directReceiver(Expression? receiver) => switch (receiver) {
    null => true,
    SimpleIdentifier(element: PrefixElement(:final fragments)) =>
      !fragments.any((f) => f.isDeferred),
    _ => false,
  };

  ValueId _negatedLiteral(IntegerLiteral literal) {
    if (literal.value case final magnitude?) {
      return _define(IntLiteral(-magnitude));
    }
    // The signed spelling can fit even when its positive magnitude cannot.
    final digits = literal.literal.lexeme.replaceAll('_', '');
    final signed = int.tryParse('-$digits');
    if (signed == null) throw const _OutsideSlice();
    return _define(IntLiteral(signed));
  }

  ValueId _libraryExpression(Expression node) => switch (node) {
    SimpleStringLiteral(:final value) => _define(StringLiteral(value)),
    ast.NullLiteral() => _define(NullLiteral()),
    BooleanLiteral(:final value) => _define(IntLiteral(value ? 1 : 0)),
    StringInterpolation(:final elements) => _interpolation(elements),
    AssignmentExpression(
      leftHandSide: SimpleIdentifier(),
      :final rightHandSide,
      operator: final operator,
      writeElement: final SetterElement setter,
    )
        when setter.enclosingElement is LibraryElement &&
            operator.lexeme == '=' =>
      _assign(setter, rightHandSide),
    BinaryExpression(
      :final leftOperand,
      rightOperand: ast.NullLiteral(),
      :final operator,
    )
        when operator.lexeme == '==' && _kind(leftOperand) == _Value.callback =>
      _define(IsNull(_expression(leftOperand))),
    _ => throw const _OutsideSlice(),
  };

  bool _listLength(Expression receiver, SimpleIdentifier member) {
    final type = receiver.staticType;
    if (!executable ||
        type is! InterfaceType ||
        _valueType(type) != .stringList) {
      return false;
    }
    return member.element is GetterElement &&
        member.element!.baseElement == type.element.getGetter('length');
  }

  ValueId _binary(BinaryExpression node) {
    final left = _expression(node.leftOperand);
    final right = _expression(node.rightOperand);
    return _integerOp(node.operator.lexeme, left, right);
  }

  ValueId _integerOp(String op, ValueId left, ValueId right) =>
      _define(switch (op) {
        '+' => IntAdd(left, right),
        '-' => IntSubtract(left, right),
        '*' => IntMultiply(left, right),
        '==' => WordEquals(left, right),
        '<' => IntLess(left, right),
        _ => throw const _OutsideSlice(),
      });

  ValueId _conditional(ConditionalExpression node) => _choose(
    _condition(node.condition),
    () => _expression(node.thenExpression),
    () => _expression(node.elseExpression),
  );

  ValueId _choose(
    ValueId test,
    ValueId Function() whenTrue,
    ValueId Function() whenFalse,
  ) {
    final yes = _block(), no = _block();
    _current.end = Branch(test, Edge(yes.id), Edge(no.id));
    _current = yes;
    final a = whenTrue(), yesExit = _current;
    _current = no;
    final b = whenFalse(), join = _block(1);
    yesExit.end = Jump(Edge(join.id, [a]));
    _current.end = Jump(Edge(join.id, [b]));
    _current = join;
    return join.parameters.single;
  }

  ValueId _interpolation(List<InterpolationElement> parts) {
    final expressions = <Expression>[];
    for (final p in parts) {
      if (p is InterpolationExpression) expressions.add(p.expression);
      if (p is InterpolationString && p.value.isNotEmpty) {
        throw const _OutsideSlice();
      }
    }
    if (expressions.length != 1) throw const _OutsideSlice();
    final e = expressions.single;
    final value = _expression(e);
    return switch (_kind(e)) {
      _Value.string => value,
      _Value.integer => _define(IntToString(value)),
      _Value.nullValue => _define(StringLiteral('null')),
      _Value.boolean => _boolText(value),
      _ => throw const _OutsideSlice(),
    };
  }

  ValueId _boolText(ValueId value) {
    final yes = _block(), no = _block(), join = _block(1);
    _current.end = Branch(value, Edge(yes.id), Edge(no.id));
    _current = yes;
    yes.end = Jump(Edge(join.id, [_define(StringLiteral('true'))]));
    _current = no;
    no.end = Jump(Edge(join.id, [_define(StringLiteral('false'))]));
    _current = join;
    return join.parameters.single;
  }

  _Kind _argumentKind(FormalParameterElement parameter, Expression argument) {
    final formal = _valueType(parameter.type), actual = _kind(argument);
    if (formal == null ||
        actual == null ||
        !_assignable(parameter.type, actual)) {
      throw const _OutsideSlice();
    }
    return _specialized(formal) ? actual : formal;
  }

  ValueId _assign(SetterElement setter, Expression expression) {
    final kind = _argumentKind(setter.formalParameters.single, expression);
    final val = _expression(expression);
    _staticCall(setter, [kind], [val]);
    return val;
  }

  ValueId _call(TopLevelFunctionElement target, ArgumentList list) {
    if (target.name == 'identical' && target.library.isDartCore) {
      final a = list.arguments[0].argumentExpression,
          b = list.arguments[1].argumentExpression;
      final left = _kind(a), right = _kind(b);
      if (left is _Instances && right is _Instances ||
          left == right &&
              const {
                _Value.integer,
                _Value.boolean,
                _Value.symbol,
              }.contains(left)) {
        return _define(WordEquals(_expression(a), _expression(b)));
      }
      throw const _OutsideSlice();
    }
    if (target.name == 'sqrt' && target.library.uri.toString() == 'dart:math') {
      final arg = list.arguments.single as Expression;
      final value = _expression(arg);
      return _define(
        DoubleSqrt(switch (_kind(arg)) {
          _Value.floating => value,
          _Value.integer => _define(IntToDouble(value)),
          _ => throw const _OutsideSlice(),
        }),
      );
    }
    if (!_signature(target, executable)) throw const _OutsideSlice();
    final arguments = <ValueId>[], types = <_Kind>[];
    for (final (i, argument) in list.arguments.indexed) {
      if (argument is! Expression) throw const _OutsideSlice();
      types.add(_argumentKind(target.formalParameters[i], argument));
      arguments.add(_expression(argument));
    }
    return _staticCall(target, types, arguments);
  }

  ValueId _staticCall(
    ExecutableElement target,
    List<_Kind> types,
    List<ValueId> arguments,
  ) => _define(
    StaticCall(
      request(target, types),
      arguments,
      signature: _callSignature(target),
    ),
  );
}
