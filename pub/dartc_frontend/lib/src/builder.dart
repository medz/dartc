part of '../dartc_frontend.dart';

bool _recordType(DartType? type) =>
    type is RecordType && type.nullabilitySuffix == .none;

typedef _Decision = void Function(_Block yes, _Block no);

/// An abrupt path already has an exceptional exit. Only the normal paths
/// supply values to their common continuation.
T? _normal<T>(T Function() emit) {
  try {
    return emit();
  } on _Abrupt {
    return null;
  }
}

final class _Block(final BlockId id, final List<ValueId> parameters) {
  final definitions = <(ValueId, MirOp)>[];
  bool cold = false;
  late Transfer end;
}

final class _Builder(
  final ExecutableElement element,
  final bool executable,
  final _Request request,
  final LibraryMir sources,
) {
  _Objects get objects => sources._objects;
  final _cells = <Element, ({ValueId area, int slot, bool heap})>{};
  _Callback? _callback;
  late final _handles = <Element, _Callback>{};
  ValueId? _enclosingContext, _context, _exceptionOut;
  int _inherited = 0;
  final _handlers = <_ExceptionKind, _Handler>{};

  /// The innermost node being built, where a refusal stops.
  AstNode? at;

  bool get _void =>
      element is ConstructorElement ||
      element.returnType is VoidType ||
      sources._discardsResult(element);
  _Breakable? _breakable;
  _TestedReceiver? _tested;
  final _locals = <Element, ValueId>{};
  final _byteLists = <Element, _ByteList>{};
  Map<Element, ValueId>? _watches;
  late final _unitViews = <Element, ValueId>{};
  late final _foreignFunctions = <Element, ForeignPrototype>{};
  Map<ValueId, Expression>? _nativeResults;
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

  /// The number of try statements around the statement being built.
  var _tries = 0;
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
          if (!_void &&
              !(_inspects &&
                  element.library.typeSystem.isNullable(element.returnType))) {
            throw const _OutsideSlice();
          }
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
    _managed = !sources._closed && types.contains(_Value.managed);
    _current = _block(types.length);
    final offset =
        _hasReceiver(element) ||
            element is LocalFunctionElement && _callback == null
        ? 1
        : 0;
    if (_callback case final action?) {
      if (!action.listener) _define(StaticCall(checkCallbackThread, []));
      _handles[action.variable] = action;
    }
    if (_hasReceiver(element)) {
      _receiverKind = types.first as _Instances;
      _this = _current.parameters.first;
      if (_receiverKind.classes.any((c) => objects.finalizable(c.element))) {
        (_retained ??= []).add(null);
      }
    }
    if (types.lastOrNull case final _CatchMode mode) {
      _inherited = mode.bits;
      _exceptionOut = _current.parameters.last;
    }
    _contexts();
    for (final (i, p) in element.formalParameters.indexed) {
      _initialize(p, types[i + offset], _current.parameters[i + offset]);
    }
  }

  MirFunction _finish(Declaration declaration, {CallSignature? signature}) =>
      MirFunction(
        declaration,
        [
          for (final block in _blocks)
            BasicBlock(
              block.id,
              block.parameters,
              block.definitions,
              block.end,
              cold: block.cold,
            ),
        ],
        signature:
            signature ??
            _callSignature(element, _types, closed: sources._closed),
      );

  void _return(Expression expression) {
    if (_neverCompletes(expression)) {
      _expression(expression);
      throw const _OutsideSlice();
    }
    final kind = _kind(expression);
    // The open/closed state of a library belongs to this activation.
    if (kind == _Value.nativeLibrary) throw const _OutsideSlice();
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
    } else if (_returned(element) == _Value.function) {
      if (kind is! _Functions ||
          kind.targets.singleOrNull != closures.factory(element)) {
        throw const _OutsideSlice();
      }
    } else if (_inspects &&
        (_returned(element) == _Value.managed ||
            expression.staticType is DynamicType && _representable(kind))) {
      final arg = _evaluated(expression, element.returnType);
      final to = _returned(element) == _Value.instance
          ? objects.declared(element.returnType)
          : _returned(element);
      if (to == null) throw const _OutsideSlice();
      _exit(_convert(arg.value, arg.kind, to));
      return;
    } else if (const {
      _Value.instance,
      _Value.weakHandle,
    }.contains(_returned(element))) {
      if (kind == null || !_assignable(element.returnType, kind)) {
        throw const _OutsideSlice();
      }
    } else if (kind != _returned(element)) {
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
      _define(
        KeepAlive(
          variable == null
              ? _this
              : _cells[variable]?.area ?? _locals[variable]!,
        ),
      );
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
        return _tryBody(statement);
      case Block(:final statements):
        final start = _retained?.length ?? 0;
        final exits = statements.any(_statement);
        if (!exits) _lastUses(start);
        _retained?.length = start;
        return exits;
      case FunctionDeclarationStatement() when _inspects:
        // A local function uses this activation's context at each reference.
        return false;
      case VariableDeclarationStatement(:final variables):
        _declare(variables);
        return false;
      case ReturnStatement(expression: final value?):
        _void ? _voidReturn(value) : _return(value);
        return true;
      case ReturnStatement() when _void:
        _finishVoid();
        return true;
      case ForStatement(:final ForParts forLoopParts):
        return _for(statement, forLoopParts);
      case WhileStatement(:final condition, :final body):
        return _loop(statement, body, condition);
      case DoStatement(:final condition, :final body):
        return _loop(statement, body, condition, testsFirst: false);
      case LabeledStatement():
        return _labeled(statement);
      case BreakStatement(:final target):
        return _leave(target, breaking: true);
      case ContinueStatement(:final target):
        return _leave(target, breaking: false);
      case ExpressionStatement(:final expression):
        // Discarding an expression never inspects its result word.
        _expression(expression, passing: true);
        return false;
      case IfStatement(caseClause: null):
        return _if(statement);
      default:
        throw const _OutsideSlice();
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
      if (_inspects) {
        if (node == _tested?.source) return _tested!.value;
        if (_firstGuard(node) case final source?) {
          return _shorted(node, source);
        }
        if (_stringExpression(node) case final value?) return value;
      }
      if (_argumentAccess(node) case final access?) {
        return _readArgument(access);
      }
      if (_parsedArgument(node) case final text?) return _parseArgument(text);
      if (_byteLists.isNotEmpty && node is! SimpleIdentifier) {
        if (_byteExpression(node) case final value?) return value;
      }
      if (_inspects && executable) {
        if (_watches != null) {
          if (_watchAccess(node) case final value?) return value;
        }
        if (node is MethodInvocation) {
          if (_stderrLine(node) case final value?) return value;
        }
      }
      if (sources.foreign != null) {
        if (_foreignExpression(node) case final value?) return value;
      }
      if (_floatingRemainder(node) case (final fn, final x, final y)) {
        return _define(NumericCall(fn, [_asDouble(x), _asDouble(y)]));
      }
      return _expressionBody(node);
    });
  }

  ValueId _primary(Expression node) => switch (node) {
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
    SimpleIdentifier(:final element)
        when _cells.containsKey(element) || _locals.containsKey(element) =>
      _local(node, element!),
    SimpleIdentifier(element: final GetterElement get) ||
    PrefixedIdentifier(
      identifier: SimpleIdentifier(element: final GetterElement get),
    ) when get.enclosingElement is LibraryElement && _directBinding(node) =>
      _inspects && get.variable.isConst
          ? _constant(get.variable.computeConstantValue(), _kind(node))
          : _read(get),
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
      target: null,
      methodName: final name,
      :final argumentList,
      typeArguments: null,
    )
        when _inspects && name.element is LocalFunctionElement =>
      _invokeFunction(name, argumentList),
    MethodInvocation(
      :final realTarget,
      typeArguments: null,
      methodName: SimpleIdentifier(
        element: final TopLevelFunctionElement target,
      ),
    )
        when _directReceiver(realTarget) =>
      _call(target, node.argumentList),
    MethodInvocation(
      realTarget: SimpleIdentifier(element: InterfaceElement()),
      typeArguments: null,
      methodName: SimpleIdentifier(element: final MethodElement target),
    )
        when target.isStatic =>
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
    SimpleStringLiteral(:final value) =>
      _inspects ? _stringConstant(value) : _define(StringLiteral(value)),
    AdjacentStrings() ||
    StringInterpolation() when _inspects => _composedString(node),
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
    if (_current.definitions.lastOrNull
        case (final id, IntLiteral(:final value))
        when id == right && value > 0) {
      if (node.operator.lexeme == '%') return _define(IntModulo(left, right));
      if (node.operator.lexeme == '~/') {
        return _define(IntQuotient(left, right));
      }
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
        !(_inspects && _representable(kind)) &&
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
      _modified(node),
    );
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
}
