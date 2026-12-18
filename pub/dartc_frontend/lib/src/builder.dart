part of '../dartc_frontend.dart';

bool _recordType(DartType? type) =>
    type is RecordType && type.nullabilitySuffix == .none;

typedef _Decision = void Function(_Block yes, _Block no);

final class _Block(final BlockId id, final List<ValueId> parameters) {
  final definitions = <(ValueId, MirOp)>[];
  late Transfer end;
}

final class _Builder(
  final ExecutableElement element,
  final bool executable,
  final _Request request,
  final LibraryMir sources,
) {
  _Objects get objects => sources._objects;
  final _cells = <Element, (ValueId, int)>{};
  ValueId? _context, _exceptionOut;
  int _inherited = 0;
  final _handlers = <_ExceptionKind, _Handler>{};

  /// The innermost node being built, where a refusal stops.
  AstNode? at;

  bool get _void =>
      element is ConstructorElement ||
      element.returnType is VoidType ||
      sources._discardsResult(element);
  _Iteration? _iteration;
  final _locals = <Element, ValueId>{};
  final _byteLists = <Element, _ByteList>{};
  final _kinds = <Element, _Kind>{};
  // A scope retains bindings, not their initial values. The receiver has
  // no variable element and never changes.
  List<VariableElement?>? _retained;
  late final _Instances _receiverKind;
  var _types = const <_Kind>[];
  bool _managed = false;
  late final ValueId _this;
  final _blocks = <_Block>[];
  late _Block _current;
  var _nextValue = 0;
  bool guarded = false;
  bool typedGuard = false;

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
        if (!_void) {
          _return(expression);
        } else if (element == sources.entry) {
          _expression(expression);
          _finishVoid();
        } else {
          _voidReturn(expression);
        }
      case BlockFunctionBody(:final block):
        if (!_statement(block)) {
          at = body;
          if (!_void) throw const _OutsideSlice();
          _finishVoid();
        }
      default:
        at = body;
        throw const _OutsideSlice();
    }
    return _finish(declaration);
  }

  void _parameters(List<_Kind> types) {
    _types = types;
    _managed = types.contains(_Value.managed);
    _current = _block(types.length);
    final offset = _hasReceiver(element) || element is LocalFunctionElement
        ? 1
        : 0;
    if (_hasReceiver(element)) {
      _receiverKind = types.first as _Instances;
      _this = _current.parameters.first;
      if (_receiverKind.classes.any((c) => objects.finalizable(c.element))) {
        (_retained ??= []).add(null);
      }
    }
    for (final (i, p) in element.formalParameters.indexed) {
      _bind(p, types[i + offset], _current.parameters[i + offset]);
    }
    if (types.lastOrNull case final _CatchMode mode) {
      _inherited = mode.bits;
      _exceptionOut = _current.parameters.last;
    }
    _contexts();
  }

  MirFunction _finish(Declaration declaration) => MirFunction(declaration, [
    for (final block in _blocks)
      BasicBlock(block.id, block.parameters, block.definitions, block.end),
  ], signature: _callSignature(element, _types));

  void _return(Expression expression) {
    if (_neverCompletes(expression)) {
      _expression(expression);
      throw const _OutsideSlice();
    }
    final kind = _kind(expression);
    if (_managed && _representation(element.returnType) == .managed) {
      if (kind != _Value.managed &&
              kind is! _Instances &&
              kind != _Value.nullValue ||
          !element.library.typeSystem.isSubtypeOf(
            expression.staticType!,
            element.returnType,
          )) {
        throw const _OutsideSlice();
      }
    } else if (_resultKind(element) == _Value.function) {
      if (kind is! _Functions ||
          kind.targets.singleOrNull != closures.factory(element)) {
        throw const _OutsideSlice();
      }
    } else if (const {
      _Value.instance,
      _Value.weakHandle,
    }.contains(_resultKind(element))) {
      if (kind == null || !_assignable(element.returnType, kind)) {
        throw const _OutsideSlice();
      }
    } else if (kind != _resultKind(element)) {
      throw const _OutsideSlice();
    }
    _exit(_expression(expression, passing: true));
  }

  void _finishVoid() => _exit(_define(NullLiteral()));

  void _bind(VariableElement variable, _Kind kind, ValueId value) {
    _locals[variable] = value;
    _kinds[variable] = kind;
    if ((kind is _Instances || kind == _Value.managed) &&
        objects.includesFinalizable(variable.type)) {
      (_retained ??= []).add(variable);
    }
  }

  void _lastUses([int from = 0]) {
    final bindings = _retained;
    if (bindings == null) return;
    for (var i = from; i < bindings.length; i++) {
      final variable = bindings[i];
      _define(KeepAlive(variable == null ? _this : _locals[variable]!));
    }
  }

  void _exit(ValueId result) {
    _lastUses();
    _current.end = Return(result);
  }

  /// Whether every path through [statement] returned.
  bool _statement(Statement statement) => _building(statement, () {
    try {
      return _statementBody(statement);
    } on _Abrupt {
      return true;
    }
  });

  /// What [build] gives for [node], which a refusal inside it names.
  T _building<T>(AstNode node, T Function() build) {
    final outer = at;
    at = node;
    try {
      final result = build();
      at = outer;
      return result;
    } on _Abrupt {
      at = outer;
      rethrow;
    }
  }

  bool _statementBody(Statement statement) {
    switch (statement) {
      case TryStatement():
        if (_modified(statement).isNotEmpty) throw const _OutsideSlice();
        return _tryBody(statement);
      case Block(:final statements):
        final start = _retained?.length ?? 0;
        final exits = statements.any(_statement);
        if (!exits) _lastUses(start);
        _retained?.length = start;
        return exits;
      case VariableDeclarationStatement(:final variables)
          when !variables.isLate:
        _declare(variables);
        return false;
      case ReturnStatement(expression: final value?):
        if (_void) {
          _voidReturn(value);
        } else {
          _return(value);
        }
        return true;
      case ReturnStatement() when _void:
        _finishVoid();
        return true;
      case ForStatement(:final forLoopParts)
          when forLoopParts is ForPartsWithDeclarations:
        _for(statement, forLoopParts);
        return false;
      case ContinueStatement(label: null):
        final loop = _iteration;
        if (loop == null) throw const _OutsideSlice();
        _lastUses(loop.retained);
        loop.steps.add((_current, _values(loop.variables)));
        return true;
      case ExpressionStatement(:final expression):
        _effect(expression);
        return false;
      case IfStatement(caseClause: null):
        return _if(statement);
      default:
        throw const _OutsideSlice();
    }
  }

  void _declare(VariableDeclarationList variables) {
    for (final variable in variables.variables) {
      final element = variable.declaredFragment!.element;
      final init = variable.initializer;
      if (init == null) {
        final kind = objects.closed(element.type);
        if (kind == null ||
            !kind.nullable ||
            element.isLate ||
            _cells.containsKey(element)) {
          throw const _OutsideSlice();
        }
        _bind(element, kind, _define(NullLiteral()));
        continue;
      }
      if (executable &&
          init is InstanceCreationExpression &&
          _localBytes(element, init)) {
        continue;
      }
      final original = _kind(init);
      final kind = original == _Value.record && element.type.isDartCoreObject
          ? _shapes(init, original)
          : original;
      final shared = kind == _Value.managed;
      if (kind == null ||
          (shared
              ? !this.element.library.typeSystem.isSubtypeOf(
                  init.staticType!,
                  element.type,
                )
              : !_assignable(element.type, kind))) {
        throw const _OutsideSlice();
      }
      final value = _represented(
        init,
        _expression(init, passing: shared),
        kind,
      );
      if (_cells[element] case final cell?) {
        if (_iteration != null) throw const _OutsideSlice();
        _define(WriteCell(cell.$1, cell.$2, value));
      }
      _bind(element, kind, value);
    }
  }

  ValueId _define(MirOp operation) {
    final id = ValueId(_nextValue++);
    _current.definitions.add((id, operation));
    return id;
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

  /// A managed word can flow through edges and returns. Operations that
  /// inspect a value must first know its representation.
  ValueId _expression(Expression node, {bool passing = false}) {
    if (_managed && _kind(node) == _Value.managed) {
      if (!passing) throw const _OutsideSlice();
      if (node is ParenthesizedExpression) {
        return _expression(node.expression, passing: true);
      }
    }
    return _building(node, () {
      if (_argumentAccess(node) case final access?) {
        return _readArgument(access);
      }
      if (_parsedArgument(node) case final text?) return _parseArgument(text);
      if (_byteLists.isNotEmpty && node is! SimpleIdentifier) {
        if (_byteExpression(node) case final value?) return value;
      }
      return _expressionBody(node);
    });
  }

  ValueId _expressionBody(Expression node) => switch (node) {
    BinaryExpression(:final operator)
        when operator.lexeme == '||' || operator.lexeme == '&&' =>
      _booleanValue(node),
    BinaryExpression(
      :final leftOperand,
      rightOperand: ast.NullLiteral(),
      :final operator,
    )
        when (operator.lexeme == '==' || operator.lexeme == '!=') &&
            (_kind(leftOperand) is _Instances ||
                _shapes(leftOperand, _kind(leftOperand)) != null) =>
      _nullTest(leftOperand, inverted: operator.lexeme == '!='),
    IsExpression(:final expression, :final type, :final notOperator) =>
      _typeOperation(expression, type.type!, inverted: notOperator != null),
    AsExpression(:final expression, :final type)
        when _shapes(expression, _kind(expression)) != null =>
      _typeOperation(expression, type.type!, cast: true),
    ListLiteral() => _listLiteral(node),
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
      _lengthOf(prefix),
    PropertyAccess(target: final target?, :final propertyName)
        when _listLength(target, propertyName) =>
      _lengthOf(target),
    SimpleIdentifier(:final element) when _cells.containsKey(element) =>
      _define(ReadCell(_cells[element]!.$1, _cells[element]!.$2)),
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
    ConditionalExpression() => _conditional(node),
    MethodInvocation(
      :final realTarget,
      typeArguments: null,
      methodName: SimpleIdentifier(
        element: final TopLevelFunctionElement target,
      ),
    )
        when _directReceiver(realTarget) =>
      _call(target, node.argumentList),
    _ => _callExpression(node),
  };

  ValueId _nullTest(Expression operand, {required bool inverted}) {
    final kind = _kind(operand);
    if (kind is! _Instances) {
      return _typeOperation(
        operand,
        element.library.typeProvider.nullType,
        inverted: inverted,
      );
    }
    final value = _expression(operand);
    if (!kind.nullable) return _define(IntLiteral(inverted ? 1 : 0));
    final test = _define(IsNull(value));
    return inverted ? _define(WordEquals(test, _define(IntLiteral(0)))) : test;
  }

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

  ValueId _binary(BinaryExpression node) {
    final left = _expression(node.leftOperand);
    final right = _expression(node.rightOperand);
    if (node.rightOperand.unParenthesized case IntegerLiteral(value: final d?)
        when node.operator.lexeme == '%' && d > 0) {
      return _define(IntModulo(left, right));
    }
    if (node.operator.lexeme == '<<') {
      _nonnegative(right);
      return _define(IntShiftLeft(left, right));
    }
    return _integerOp(node.operator.lexeme, left, right);
  }

  ValueId _integerOp(String op, ValueId left, ValueId right) =>
      _define(switch (op) {
        '+' => IntAdd(left, right),
        '-' => IntSubtract(left, right),
        '*' => IntMultiply(left, right),
        '&' => IntAnd(left, right),
        '==' => WordEquals(left, right),
        '<' => IntLess(left, right),
        '>' => IntLess(right, left),
        '<=' => _not(IntLess(right, left)),
        '>=' => _not(IntLess(left, right)),
        '!=' => _not(WordEquals(left, right)),
        _ => throw const _OutsideSlice(),
      });

  WordEquals _not(MirOp condition) =>
      WordEquals(_define(condition), _define(IntLiteral(0)));

  ValueId _conditional(ConditionalExpression node) {
    final kind = _kind(node);
    final abrupt =
        _neverCompletes(node.thenExpression) ||
        _neverCompletes(node.elseExpression);
    if (kind != _Value.integer &&
        kind != _Value.managed &&
        kind is! _Shapes &&
        kind is! _Instances &&
        kind is! _Functions &&
        !(abrupt && kind != null) &&
        !_neverCompletes(node)) {
      throw const _OutsideSlice();
    }
    return _arms(
      _condition(node.condition),
      () => _joined(node.thenExpression, kind),
      () => _joined(node.elseExpression, kind),
    );
  }

  ValueId _choose(
    ValueId test,
    ValueId Function() whenTrue,
    ValueId Function() whenFalse,
  ) => _arms(_decision(test), whenTrue, whenFalse);

  ValueId _arms(
    _Decision test,
    ValueId Function() whenTrue,
    ValueId Function() whenFalse,
  ) {
    final yes = _block(), no = _block();
    test(yes, no);
    _current = yes;
    ValueId? arm(ValueId Function() emit) {
      try {
        return emit();
      } on _Abrupt {
        return null;
      }
    }

    final a = arm(whenTrue), yesExit = _current;
    _current = no;
    final b = arm(whenFalse);
    if (a == null) return b ?? (throw const _Abrupt());
    if (b == null) {
      _current = yesExit;
      return a;
    }
    final join = _block(1);
    yesExit.end = Jump(Edge(join.id, [a]));
    _current.end = Jump(Edge(join.id, [b]));
    _current = join;
    return join.parameters.single;
  }

  _Kind _argumentKind(FormalParameterElement parameter, Expression argument) {
    final formal = _valueType(parameter.type), kind = _kind(argument);
    final actual = kind == _Value.record && formal == _Value.object
        ? _shapes(argument, kind)
        : kind;
    if (actual is _Shapes && !_specialized(formal)) throw const _OutsideSlice();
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
    _staticCall(setter, [kind], [_represented(expression, val, kind)]);
    return val;
  }
}
