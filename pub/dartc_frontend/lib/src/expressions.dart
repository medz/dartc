part of '../dartc_frontend.dart';

/// Translates an expression by the kind of its node. An operand gives a typed
/// value first, then its kind selects the family that goes on.
extension on _Builder {
  _Typed _expression(Node node) {
    final value = _evaluate(node);
    return element.library.takesViews && source.kind(node) != .thisExpression
        ? value
        : _outOfView(value);
  }

  /// The value of [node], which can be a view.
  _Typed _evaluate(Node node) => _building(node, () {
    if (source.kind(node) == .cascadeTarget) return _cascaded!;
    if (_tested case final tested? when node == tested.source) {
      return tested.value;
    }
    if (_firstGuard(node) case final target?) return _shorted(node, target);
    final value = _translate(node), type = source.type(node);
    if (_neverCompletes(type)) _unreachable();
    final own = value.type == null ? value.typed(scope.resolve(type)) : value;
    if (source.isMadeFunction(node)) return _callOf(node, own);
    return switch (source.kind(node)) {
      .name || .property || .nullProperty || .shorthand => own,
      _ => _instantiated(own, source.instantiation(node)),
    };
  });

  /// The function that the method `call` of [value] is, which is the value of
  /// [node].
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/inference.md#L1186-L1221)
  _Typed _callOf(Node node, _Typed value) {
    final call = _property(
      value,
      node,
      'call',
      source.callOf(node),
      type: source.type(node),
    );
    return _instantiated(
      call,
      source.callInstantiation(node),
    ).typed(scope.resolve(source.coerced(node)));
  }

  /// The type of the value that [_expression] gives for [node].
  DartType _typeOf(Node node) =>
      source.isMadeFunction(node) ? source.coerced(node) : source.type(node);

  _Typed _translate(Node node) {
    final left = source.left(node), right = source.right(node);
    final kind = source.kind(node);
    switch (kind) {
      case .parenthesized:
        return _evaluate(left);
      case .constant:
        return _constant(source.constant(left));
      case .list:
        return _listLiteral(node);
      case .setOrMap:
        return _setOrMapLiteral(node);
      case .record:
        return _recordLiteral(node);
      case .name || .property || .nullProperty || .shorthand:
        return _named(node);
      case .element || .nullElement:
        return _indexed(node);
      case .thisExpression || .superExpression:
        return _receiver(node);
      case .notNull:
        return _nonNull(left, source.type(node));
      case _ when kind.isAssignment:
        return _update(node, left, right);
      case _ when kind.isIncrement:
        return _update(node, left);
      case .negate || .complement || .not:
        return _prefix(node, kind, left);
      case .conditional:
        final parts = source.tree.rightPlace(node);
        return _arms(
          _condition(left),
          () => _arm(source.tree.nodeAt(parts, 0), node),
          () => _arm(source.tree.nodeAt(parts, 1), node),
          _modified(node),
        );
      case .isType || .isNotType:
        return _test(
          _expression(left),
          source.type(right),
          inverted: kind == .isNotType,
        );
      case .asType:
        final type = source.type(right);
        return _refined(_evaluated(left, type), type);
      case .awaiting when _future != null || _generator != null:
        return _await(left, source.type(node));
      case .throwing:
        return _sourceThrow(left);
      case .create || .call when source.isCreation(node):
        return _construct(node);
      case .call when source.isOverride(node):
        return _expression(source.values(node).single);
      case .call:
        return _invocation(node, left);
      case .function:
        return _closure(source.functions[node]!);
      case .instantiate:
        return _explicit(node, left);
      case .cascade || .nullCascade:
        return _cascade(node, left);
      case .switchExpression:
        return _switched(node);
      case .assignPattern:
        return _destructure(left, right, assigns: true);
      default:
        return _operators.containsKey(kind)
            ? _binary(node, kind, left, right)
            : _literalValue(node, kind);
    }
  }

  /// The type [e] that [node] names, with the type [arguments] behind it if
  /// there are any.
  _Typed _typeLiteral(Node node, Element? e, [List<DartType>? arguments]) {
    _checkLoaded(node);
    final types = switch (e) {
      TypeParameterElement(:final type) => type.id,
      InstanceElement(:final id) || TypeAliasElement(:final id) =>
        arguments == null
            ? model.headers.typeWithDefaults(id)
            : model.headers.typeOf(id, [for (final t in arguments) t.id]),
      _ => throw const _OutsideSlice(),
    };
    return _typeValue(model.type(types));
  }

  /// A type or a generic function with type arguments behind it.
  _Typed _explicit(Node node, Node left) {
    final types = source.arguments(node), e = source.meant(left);
    if (e is InstanceElement || e is TypeAliasElement) {
      return _typeLiteral(left, e, types);
    }
    final value = _expression(left), call = source.meant(node);
    return _instantiated(
      call == null ? value : _property(value, left, 'call', call),
      types,
    );
  }

  _Typed _literalValue(Node node, Kind kind) {
    final tree = source.tree, start = tree.start(node);
    switch (kind) {
      case .integer:
        return source.type(node).isDartCoreDouble
            ? _double(source.numbers.whole(start)!)
            : _number(source.numbers.integer(start)!);
      case .floating:
        return _double(source.numbers.floating(start));
      case .trueLiteral:
        return _flag(true);
      case .falseLiteral:
        return _flag(false);
      case .nullLiteral:
        return _null;
      case .symbol:
        final text = source.text(tree.leftName(node));
        // The name of a library is public, whatever its identifiers.
        return _symbol(text, text.contains('.') ? null : library);
      case .string:
        return _text(stringOf(tree, node)!);
      case .adjacentStrings || .interpolation:
        return _composedString(node);
      default:
        throw const _OutsideSlice();
    }
  }

  /// What the member that [node] names belongs to, and its name. Without a
  /// target it is in the enclosing scope, or `this` has it.
  (Node?, String) _selection(Node node) {
    final tree = source.tree;
    switch (source.kind(node)) {
      case .name || .shorthand:
        return (null, source.text(tree.leftName(node)));
      case .property || .nullProperty:
        return (source.left(node), source.text(tree.rightName(node)));
      default:
        throw const _OutsideSlice();
    }
  }

  /// The value that a name denotes: a variable, a function or a member.
  _Typed _named(Node node) {
    final e = source.meant(node), type = source.type(node);
    _Typed read(_Typed value) =>
        _refined(_instantiated(value, source.instantiation(node)), type);
    if (e is VariableElement && _locals.containsKey(e)) {
      return read(_readVariable(e));
    }
    final (target, name) = _selection(node);
    switch (e) {
      case InstanceElement() || TypeAliasElement() || TypeParameterElement():
        return _typeLiteral(node, e);
      case TopLevelFunctionElement() ||
          LocalFunctionElement() ||
          MethodElement(isStatic: true) ||
          ConstructorElement():
        return _functionValue(node, target, e);
      case null when source.body.meaning(node).kind == .static:
        // A class can have a constructor without a declaration.
        return _functionValue(node, target, null);
      case null when _deferredPrefix(target) != null:
        return _boundMethod(
          _importMethod('loadLibrary'),
          _deferredImport(_deferredPrefix(target)!),
        );
      case final GetterElement get when _ownerless(get):
        _checkLoaded(target);
        return read(_global(get));
      case final GetterElement get when _isPlaceAddress(get):
        return _placeAddress(source.bare(target!));
      default:
        break;
    }
    final value = _property(_receiver(target), target, name, e, node: node);
    // No promotion tells more of a method than the receiver does.
    return e is MethodElement
        ? _instantiated(value, source.instantiation(node))
        : read(value);
  }

  _Typed _receiver(Node? node) {
    if (node == null ||
        source.kind(node) == .superExpression ||
        source.kind(node) == .thisExpression && node != _tested?.source) {
      return _this ?? (throw const _OutsideSlice());
    }
    return _evaluate(node);
  }

  /// Members that the libraries of the language declare are part of the
  /// value's kind. Others are looked up in its classes.
  _Typed _property(
    _Typed receiver,
    Node? target,
    String name,
    Element? resolved, {
    DartType? type,
    Node? node,
  }) {
    if (resolved case final GetterElement get when _isExtension(get)) {
      return _extensionCall(
        get,
        receiver,
        const [],
        target: target,
        type: type,
      );
    }
    if (resolved case final MethodElement method when _isExtension(method)) {
      return _boundMethod(
        _extensionMember(method, target: target, type: type),
        receiver,
      );
    }
    if ((resolved?.library.isInSdk ?? true) || _isPrimitive(resolved)) {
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
      case null when target != null && _isDynamic(source.type(target)):
        return _dynamicField(receiver, name);
      case final GetterElement get when _instanceMember(get):
        return _field(receiver, target, get, on: type, name: node);
      case final MethodElement method when _instanceMember(method):
        return _extracted(receiver, target, method, on: type);
      default:
        throw const _OutsideSlice();
    }
  }

  /// Whether any member can be asked of a value of [type], which is dynamic
  /// or a type variable with such a bound.
  /// [Bounded types](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L13128-L13135)
  bool _isDynamic(DartType type) => switch (type) {
    TypeParameterType(:final element) => _isDynamic(element.bound),
    _ => type is DynamicType,
  };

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

  /// An element of the receiver, by the family the receiver belongs to.
  _Typed _indexed(Node node) =>
      _refined(_elementPlace(node).read(), source.type(node));

  /// [Null shorting](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/feature-specification.md#L1446-L1510).
  /// Find the first conditional receiver in evaluation order. Selectors
  /// continue a chain. A parenthesized expression starts a new one.
  Node? _firstGuard(Node node) {
    Node? first;
    while (node != _tested?.source) {
      final left = source.left(node), kind = source.kind(node);
      switch (kind) {
        case .nullProperty || .nullElement:
          if (_canBeAbsent(left)) first = left;
          node = left;
        case .property || .element || .notNull || .instantiate:
          node = left;
        case .call when !source.isCreation(node) && !source.isOverride(node):
          node = left;
        case _ when kind.isAssignment || kind.isIncrement:
          node = left;
        default:
          return first;
      }
    }
    return first;
  }

  /// Whether a conditional member access tests [target]. The name of a type is
  /// no value.
  bool _canBeAbsent(Node target) =>
      target != _tested?.source && !source.isNoValue(target);

  /// Bind the receiver once, before evaluating any arguments. Each
  /// continuation consumes a guard, even for a statically non-null value.
  _Typed _shorted(Node node, Node target) {
    final value = _expression(target);
    if (value.kind == _Value.nullValue) return _null;
    final absent = _isNull(value);
    _Typed present() {
      final outside = _tested;
      final type = model.promoteToNonNull(_receiverType(target));
      _tested = (source: target, value: _present(value, type));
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
typedef _TestedReceiver = ({Node source, _Typed value});
