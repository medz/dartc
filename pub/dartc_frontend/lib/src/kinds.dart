part of '../dartc_frontend.dart';

sealed class _Kind() {
  String get key;
}

/// The value kinds this front end builds.
enum _Value() implements _Kind {
  integer,
  floating,
  boolean,
  stringList,
  list,
  argument,
  string,
  object,
  nullValue,
  callback,
  record,
  recordCallback,
  instance,
  weakHandle,
  nativeAddress,
  aggregate,
  nativeLibrary,
  foreignFunction,
  nativeCallback,
  allocate,
  free,
  managed,
  invocation,
  dynamicValue,
  symbol,
  function,
  context,
  heapContext;

  @override
  String get key => name;
}

int _recordWidth(DartType? type) {
  if (type is! RecordType || type.nullabilitySuffix != .none) return 0;
  bool word(RecordTypeField f) =>
      f.type.isDartCoreInt && f.type.nullabilitySuffix == .none;
  if (!type.positionalFields.every(word) || !type.namedFields.every(word)) {
    return 0;
  }
  return type.positionalFields.length + type.namedFields.length;
}

bool _onlyNull(DartType type) =>
    type.isDartCoreNull ||
    type is NeverType && type.nullabilitySuffix == .question;

_Value? _valueType(DartType? type) {
  if (type == null) return null;
  if (type is DynamicType) return .dynamicValue;
  if (_onlyNull(type)) return .nullValue;
  if (type.isDartCoreObject) return .object;
  if (type is FunctionType) return _functionType(type);
  if (type is InterfaceType &&
      (type.element is ClassElement || type.element is EnumElement) &&
      !type.element.library.isInSdk &&
      type.typeArguments.isEmpty) {
    final base = type.element.supertype;
    if (type.nullabilitySuffix == .none &&
        (_ffi(base, 'Struct') || _ffi(base, 'Union'))) {
      return .aggregate;
    }
    return .instance;
  }
  if (type.isDartCoreNum) return .managed;
  if (type.nullabilitySuffix != .none) {
    return type.isDartCoreInt ||
            type.isDartCoreDouble ||
            type.isDartCoreBool ||
            type.isDartCoreString
        ? .managed
        : null;
  }
  if (_ffi(type, 'NativeFinalizer')) return .weakHandle;
  if (type is InterfaceType &&
      _ffi(type, 'Pointer') &&
      _nativeCallback(type.typeArguments.single)) {
    return .nativeCallback;
  }
  if (_ffi(type, 'Pointer')) return .nativeAddress;
  if (_ffi(type, 'DynamicLibrary')) return .nativeLibrary;
  if (type is InterfaceType &&
      type.element.library.isDartCore &&
      const {
        'WeakReference',
        'Expando',
        'Finalizer',
      }.contains(type.element.name)) {
    return .weakHandle;
  }
  if (type.isDartCoreFunction) return .function;
  if (type.isDartCoreString) return .string;
  if (type.isDartCoreInt) return .integer;
  if (type.isDartCoreDouble) return .floating;
  if (type.isDartCoreBool) return .boolean;
  if (type.isDartCoreSymbol) return .symbol;
  if (type is InterfaceType &&
      type.element is ClassElement &&
      type.element.library.isDartCore &&
      type.element.name == 'Invocation') {
    return .invocation;
  }
  if (_recordWidth(type) != 0) return .record;
  if (type is InterfaceType &&
      type.isDartCoreList &&
      type.typeArguments.single.isDartCoreString &&
      type.typeArguments.single.nullabilitySuffix == .none) {
    return .stringList;
  }
  if (_listOf(type) != null) return .list;
  return null;
}

_Value? _functionType(FunctionType type) {
  if (type.typeParameters.isEmpty &&
      type.formalParameters.length == 1 &&
      type.formalParameters.single.isRequiredPositional) {
    final arg = type.formalParameters.single.type;
    if (type.nullabilitySuffix == .none) {
      if (_voidPointer(type.returnType) && _int(arg)) return .allocate;
      if (type.returnType is VoidType && _voidPointer(arg)) return .free;
    }
    if (type.returnType is VoidType &&
        arg.isDartCoreString &&
        arg.nullabilitySuffix == .none) {
      return .callback;
    }
    if (type.nullabilitySuffix == .none &&
        type.returnType.isDartCoreInt &&
        type.returnType.nullabilitySuffix == .none &&
        _recordWidth(arg) > 0) {
      return .recordCallback;
    }
  }
  if (type.nullabilitySuffix != .none) return null;
  if (type.typeParameters.isEmpty &&
      type.returnType is! FunctionType &&
      (type.returnType is VoidType || _valueType(type.returnType) != null) &&
      type.formalParameters.every(
        (p) => p.type is! FunctionType && _valueType(p.type) != null,
      )) {
    return .function;
  }
  return null;
}

bool _int(DartType? type) =>
    type != null && type.isDartCoreInt && type.nullabilitySuffix == .none;

bool _neverCompletes(Expression expression) =>
    expression.staticType is NeverType &&
    expression.staticType!.nullabilitySuffix == .none;

extension on _Builder {
  /// A source promotion can narrow dispatch, never change a word.
  _Instances _promoted(_Instances original, DartType type) {
    final system = element.library.typeSystem;
    final nullable = original.nullable && !system.isNonNullable(type);
    if (type is! InterfaceType || !objects.classes.containsKey(type.element)) {
      return nullable ? original : original.nonNull;
    }
    final choices = original.classes
        .where((c) => system.isSubtypeOf(c.element.thisType, type))
        .toList();
    if (choices.isEmpty) throw const _OutsideSlice();
    return _Instances(choices, nullable: nullable);
  }

  _Kind? _nonNullKind(_Kind? kind, DartType type) => switch (kind) {
    final _Instances v => v.nonNull,
    _Value.managed || _Value.nullValue => _precise(type),
    _ => kind,
  };

  _Kind? _kind(Expression node) {
    if (_inspects) {
      if (node == _tested?.source) return _tested!.kind;
      if (_firstGuard(node) != null) return _Value.managed;
      // Shortening adds null to the result. On the present edge the
      // member still supplies its declared word, including a raw unit.
      if (node == _tested?.terminal) {
        if (node
            case MethodInvocation(
              target: final source?,
              methodName: SimpleIdentifier(element: final MethodElement method),
            )
            when _stringMember(source, method)) {
          return _precise(method.returnType);
        }
        if (node case IndexExpression(element: final method?)
            when method.library.isDartCore) {
          return _precise(method.returnType);
        }
      }
      if (node
          case PropertyAccess(
                propertyName: SimpleIdentifier(
                  element: final GetterElement get,
                ),
              ) ||
              CompoundAssignmentExpression(readElement: final GetterElement get)
          when node == _tested?.terminal && _hasReceiver(get)) {
        return _precise(get.returnType);
      }
    }
    if (node
        case FunctionExpressionInvocation(:final function) ||
            MethodInvocation(
              target: final function?,
              methodName: SimpleIdentifier(name: 'call'),
            )) {
      if (_kind(function) case final _Functions f) return _invokedKind(f);
    }
    return _listKind(node) ?? _ordinaryKind(node);
  }

  /// A known null stays known at conditional accesses. Inside a promoted
  /// non-null arm the expression still has to agree with its static type,
  /// even when this particular specialization cannot reach the arm.
  _Kind? _readKind(_Kind stored, DartType type) => switch (stored) {
    _Shapes() => _narrow(stored, type),
    _Instances() => _promoted(stored, type),
    _Value.nullValue
        when _inspects && element.library.typeSystem.isNonNullable(type) =>
      _precise(type),
    _Value.managed when _inspects => _precise(type),
    _ => stored,
  };

  _Kind? _ordinaryKind(Expression node) => switch (node) {
    // num.unary- preserves the receiver's numeric kind, including
    // when a call with a num return type produced a scalar.
    PrefixExpression(:final operand, :final operator)
        when operator.lexeme == '-' && _kind(operand) == _Value.floating =>
      _Value.floating,
    BinaryExpression() ||
    MethodInvocation() when _floatingRemainder(node) != null => _Value.floating,
    MethodInvocation(
      methodName: SimpleIdentifier(
        element: final TopLevelFunctionElement method,
      ),
      :final argumentList,
    )
        when method.name == 'pow' &&
            method.library.uri.toString() == 'dart:math' =>
      _powerKind(argumentList),
    MethodInvocation(
      target: final source?,
      methodName: SimpleIdentifier(name: 'toString'),
      argumentList: ArgumentList(arguments: []),
    )
        when _inspects && _representable(_kind(source)) =>
      _Value.string,
    PrefixedIdentifier() ||
    PropertyAccess() ||
    IndexExpression() when _argumentAccess(node) != null => _Value.argument,
    ListLiteral() => _listShape(node),
    FunctionExpression()
        when _inspects && _valueType(node.staticType) == null =>
      _functionKind(node),
    PostfixExpression(:final operand, :final operator)
        when _inspects && operator.lexeme == '!' =>
      _nonNullKind(_kind(operand), node.staticType!),
    AssignmentExpression(:final rightHandSide, :final operator)
        when operator.lexeme == '=' =>
      _kind(rightHandSide),
    PrefixedIdentifier(:final prefix)
        when _recordType(prefix.staticType) && _kind(prefix) is _Shapes =>
      _Value.integer,
    PropertyAccess(target: final target?)
        when _recordType(target.staticType) && _kind(target) is _Shapes =>
      _Value.integer,
    AsExpression(:final expression, :final type)
        when _inspects && _representable(_kind(expression)) =>
      _precise(type.type!),
    AsExpression(:final expression, :final type) => switch (_shapes(
      expression,
      _kind(expression),
    )) {
      final shapes? => _narrow(shapes, type.type!),
      null => _valueType(node.staticType),
    },
    SimpleIdentifier(:final element) when _kinds.containsKey(element) =>
      _readKind(_kinds[element]!, node.staticType!),
    ParenthesizedExpression(:final expression) => _kind(expression),
    ThisExpression() ||
    SuperExpression() when _hasReceiver(element) => _receiverKind,
    InstanceCreationExpression() => _instanceKind(node),
    FunctionExpressionInvocation() => _valueType(node.staticType),
    MethodInvocation(methodName: SimpleIdentifier(element: final callee))
        when (callee is TopLevelFunctionElement ||
                callee is MethodElement && callee.isStatic) &&
            _managed &&
            _referenceEntry(callee as ExecutableElement, null) != null =>
      _representation(callee.returnType),
    ConditionalExpression(:final thenExpression, :final elseExpression) =>
      _conditionalKind(thenExpression, elseExpression),
    _ => switch (_valueType(node.staticType)) {
      _Value.dynamicValue => _dynamicKind(node),
      _Value.function => _functionKind(node),
      _Value.instance => objects.declared(node.staticType!),
      _Value.weakHandle => _weakKind(node.staticType),
      _Value.list || _Value.stringList => _declaredList(node),
      _Value.object when _inspects => _Value.managed,
      final value => value,
    },
  };
}
