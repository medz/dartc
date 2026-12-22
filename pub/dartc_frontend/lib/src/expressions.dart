part of '../dartc_frontend.dart';

/// Translates an expression by the class of its node. An operand gives a
/// typed value first, then its kind selects the family that goes on.
extension on _Builder {
  _Typed _expression(Expression node) => _building(node, () {
    if (_tested case final tested? when node == tested.source) {
      return tested.value;
    }
    if (_firstGuard(node) case final source?) return _shorted(node, source);
    final value = _translate(node);
    return _neverCompletes(node) ? _unreachable() : value;
  });

  _Typed _translate(Expression node) => switch (node) {
    ParenthesizedExpression(:final expression) => _expression(expression),
    ListLiteral() => _listLiteral(node),
    SetOrMapLiteral() => _setOrMapLiteral(node),
    RecordLiteral() => _recordLiteral(node),
    Literal() => _literalValue(node),
    SimpleIdentifier() ||
    PrefixedIdentifier() ||
    PropertyAccess() ||
    DotShorthandPropertyAccess() => _named(node),
    IndexExpression() => _indexed(node),
    ThisExpression() || SuperExpression() => _receiver(node),
    AssignmentExpression(:final leftHandSide, :final rightHandSide) => _update(
      node,
      leftHandSide,
      node.operator.lexeme,
      rightHandSide,
    ),
    PostfixExpression(:final operand, :final operator)
        when operator.lexeme == '!' =>
      _nonNull(operand, node.staticType!),
    PrefixExpression(:final operand, :final operator) ||
    PostfixExpression(:final operand, :final operator)
        when node is CompoundAssignmentExpression &&
            const {'++', '--'}.contains(operator.lexeme) =>
      _update(node, operand, operator.lexeme),
    PrefixExpression() => _prefix(node),
    BinaryExpression() => _binary(node),
    ConditionalExpression() => _arms(
      _condition(node.condition),
      () => _expression(node.thenExpression),
      () => _expression(node.elseExpression),
      _modified(node),
    ),
    IsExpression(:final expression, :final type, :final notOperator) => _test(
      _expression(expression),
      type.type!,
      inverted: notOperator != null,
    ),
    AsExpression(:final expression, :final type) => _refined(
      _evaluated(expression, type.type!),
      type.type!,
    ),
    AwaitExpression() when _future != null || _generator != null => _await(
      node,
    ),
    ThrowExpression(:final expression) => _sourceThrow(expression),
    RethrowExpression() => _rethrow(),
    InstanceCreationExpression() => _construct(node),
    FunctionExpression() ||
    ConstructorReference() ||
    ast.FunctionReference() ||
    ImplicitCallReference() => _functionValue(node),
    FunctionExpressionInvocation() => _applied(node),
    MethodInvocation() => _invocation(node),
    DotShorthandInvocation(:final memberName, :final argumentList)
        when memberName.element is MethodElement =>
      _call(
        memberName.element as MethodElement,
        argumentList,
        node.typeArgumentTypes,
      ),
    DotShorthandConstructorInvocation() => _constructed(
      node.constructorName.element as ConstructorElement?,
      node,
      node.argumentList,
      constant: node.isConst,
    ),
    TypeLiteral(:final type) when _directType(type) => _typeValue(type.type!),
    CascadeExpression() => _cascade(node),
    ExtensionOverride(:final argumentList) => _expression(
      argumentList.arguments.single.argumentExpression,
    ),
    SwitchExpression() => _switched(node),
    PatternAssignment(:final pattern, :final expression) => _destructure(
      pattern,
      expression,
    ),
    _ => throw const _OutsideSlice(),
  };

  _Typed _literalValue(Expression node) => switch (node) {
    IntegerLiteral() when node.staticType!.isDartCoreDouble => _double(
      _exactDouble(node),
    ),
    IntegerLiteral(:final value?) => _number(value),
    DoubleLiteral(:final value) => _double(value),
    BooleanLiteral(:final value) => _flag(value),
    ast.NullLiteral() => _null,
    SymbolLiteral() => _symbol(_symbolText(node), library),
    SimpleStringLiteral(:final value) => _text(value),
    AdjacentStrings() || StringInterpolation() => _composedString(node),
    _ => throw const _OutsideSlice(),
  };

  /// The source of a member and its name. A null source is the enclosing
  /// scope, or `this` for an instance member.
  (Expression?, SimpleIdentifier) _selection(Expression node) => switch (node) {
    SimpleIdentifier() => (null, node),
    PrefixedIdentifier(:final prefix, :final identifier) => (
      prefix,
      identifier,
    ),
    PropertyAccess(:final propertyName, :final isNullAware)
        when !isNullAware || !_canBeAbsent(_targetOf(node)) =>
      (_targetOf(node), propertyName),
    DotShorthandPropertyAccess(:final propertyName) => (null, propertyName),
    _ => throw const _OutsideSlice(),
  };

  /// The value that a name denotes: a variable, a function or a member.
  _Typed _named(Expression node) {
    if (node case SimpleIdentifier(:final element?)) {
      final variable = _shared(element);
      if (variable is VariableElement && _locals.containsKey(variable)) {
        return _refined(_readVariable(variable), node.staticType!);
      }
    }
    final (source, member) = _selection(node);
    switch (member.element) {
      case TopLevelFunctionElement() ||
          LocalFunctionElement() ||
          MethodElement(isStatic: true) ||
          ConstructorElement():
        return _functionValue(node);
      case final GetterElement get when _ownerless(get):
        if (!_staticSource(source)) throw const _OutsideSlice();
        return _refined(_global(get), node.staticType!);
    }
    final value = _instantiated(
      _property(_receiver(source), source, member.name, member.element),
      _tearOffTypes(node),
    );
    // No promotion tells more of a method than the receiver does.
    return member.element is MethodElement
        ? value
        : _refined(value, node.staticType!);
  }

  _Typed _receiver(Expression? node) {
    if (node == null ||
        node is SuperExpression ||
        node is ThisExpression && node != _tested?.source) {
      return _this ?? (throw const _OutsideSlice());
    }
    return _expression(node);
  }

  /// Members that the libraries of the language declare are part of the
  /// value's kind. Others are looked up in its classes.
  _Typed _property(
    _Typed receiver,
    Expression? source,
    String name,
    Element? resolved, {
    DartType? type,
  }) {
    if (resolved case final GetterElement get when _isExtension(get)) {
      return _extensionCall(
        get,
        receiver,
        const [],
        source: source,
        type: type,
      );
    }
    if (resolved case MethodElement(:final baseElement)
        when _isExtension(baseElement)) {
      return _boundMethod(
        _extensionMember(baseElement, source: source, type: type),
        receiver,
      );
    }
    if ((resolved?.library?.isInSdk ?? true) || _isPrimitive(resolved)) {
      final known = switch (receiver.kind) {
        _Memory(type: .bytes) when name == 'length' => _integer(
          receiver.lanes[1],
        ),
        final _Storage kind => _integer(_slotCount(kind, receiver.word)),
        _Record() => _recordProperty(receiver, name),
        _Value.integer => _parity(receiver.word, name),
        _Functions(nullable: false) => _functionMember(
          receiver,
          _message(.getter, name),
          const [],
        ),
        _ => null,
      };
      if (known != null) return known;
    }
    switch (resolved) {
      case null when source?.staticType is DynamicType:
        return _dynamicField(receiver, name);
      case final GetterElement get when _instanceMember(get):
        return _field(receiver, source, get);
      case final MethodElement method when _instanceMember(method):
        return _extracted(receiver, source, method);
      default:
        throw const _OutsideSlice();
    }
  }

  bool _instanceMember(ExecutableElement e) =>
      _hasReceiver(e) && !_isExtension(e);

  _Typed? _parity(ValueId value, String name) {
    if (name != 'isEven' && name != 'isOdd') return null;
    final bit = _define(IntAnd(value, _literal(1)));
    return _boolean(name == 'isOdd' ? bit : _define(_isZero(bit)));
  }

  /// Whether [accessor] belongs to a library or a class, not to an object.
  bool _ownerless(PropertyAccessorElement accessor) =>
      accessor.isStatic || accessor.enclosingElement is LibraryElement;

  /// Whether naming a static member through [source] loads no library.
  bool _staticSource(Expression? source) => switch (source) {
    SimpleIdentifier(element: PrefixElement()) => _directReceiver(source),
    PrefixedIdentifier(:final prefix) => _directReceiver(prefix),
    _ => true,
  };

  // A deferred prefix needs a load check before argument evaluation.
  bool _directReceiver(Expression? receiver) => switch (receiver) {
    null => true,
    SimpleIdentifier(element: PrefixElement(:final fragments)) =>
      !fragments.any((f) => f.isDeferred),
    _ => false,
  };

  /// An element of the receiver, by the family the receiver belongs to.
  _Typed _indexed(IndexExpression node) =>
      _refined(_elementPlace(node).read(), node.staticType!);

  /// [Null shorting](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md#L1446-L1510).
  /// Find the first conditional receiver in evaluation order. Selectors
  /// continue a chain. A parenthesized expression starts a new one.
  Expression? _firstGuard(Expression node) {
    Expression? first;
    while (node != _tested?.source) {
      switch (node) {
        case IndexExpression(target: final target?, :final isNullAware) ||
            PropertyAccess(target: final target?, :final isNullAware) ||
            MethodInvocation(target: final target?, :final isNullAware):
          if (isNullAware && _canBeAbsent(target)) first = target;
          node = target;
        case AssignmentExpression(:final leftHandSide):
          node = leftHandSide;
        case PostfixExpression(:final operand):
          node = operand;
        case PrefixExpression(:final operand, :final operator)
            when operator.lexeme == '++' || operator.lexeme == '--':
          node = operand;
        case FunctionExpressionInvocation(:final function) ||
            ast.FunctionReference(:final function):
          node = function;
        default:
          return first;
      }
    }
    return first;
  }

  /// Whether a conditional member access tests [target]. The name of a type is
  /// no value.
  bool _canBeAbsent(Expression? target) =>
      target != _tested?.source &&
      switch (target) {
        SimpleIdentifier(:final element) ||
        PrefixedIdentifier(
          :final element,
        ) => element is! InstanceElement && element is! TypeAliasElement,
        _ => true,
      };

  /// Bind the receiver once, before evaluating any arguments. Each
  /// continuation consumes a guard, even for a statically non-null value.
  _Typed _shorted(Expression node, Expression source) {
    final value = _expression(source);
    if (value.kind == _Value.nullValue) return _null;
    final absent = _isNull(value);
    _Typed present() {
      final outside = _tested;
      final type = library.typeSystem.promoteToNonNull(_receiverType(source));
      _tested = (source: source, value: _present(value, type));
      try {
        return _expression(node);
      } finally {
        _tested = outside;
      }
    }

    return absent == null
        ? present()
        : _choose(absent, () => _null, present, _modified(node));
  }
}

/// The receiver of the innermost null-aware access that was not null.
typedef _TestedReceiver = ({Expression source, _Typed value});
