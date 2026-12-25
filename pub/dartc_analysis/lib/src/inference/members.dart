part of '../inference.dart';

/// What the members of a program are made of.
extension InferenceOfMembers on Inference {
  /// Looks at a function, a constructor or a variable.
  TypedBody infer() {
    final node = _declarations.nodeOf(_owner);
    _function = _Function(modifiers: .none, wanted: TypeId.unknown);
    switch (_declarations.kind(_owner)) {
      case .function:
        _inferFunction(FunctionParts(_tree.rightPlace(node)));
      case .constructor:
        _inferConstructor(ConstructorParts(_tree.rightPlace(node)));
      case .variable when _tree.kind(node) == .variable:
        final value = _tree.rightNode(node);
        if (!value.isNone) {
          _bindAround();
          _binder.bind(value);
          _declareAround();
          _inferAs(value, _program.members.typeOf(_owner));
        }
      case .constant:
        _inferEnumConstant(node);
      default:
        break;
    }
    return body
      ..addLocals(_locals)
      ..pack();
  }

  /// The type of a variable without one, by its value.
  TypeId initialType() {
    final node = _declarations.nodeOf(_owner), kind = _tree.kind(node);
    _function = _Function(modifiers: .none, wanted: TypeId.unknown);
    if (kind == .enumConstant) return _inferEnumConstant(node);
    final value = kind == .parameter
        ? ParameterParts(_tree.rightPlace(node)).byDefault(_tree)
        : _tree.rightNode(node);
    if (kind == .parameter) return _declaredByDefault(value);
    if (value.isNone) return TypeId.dynamicType;
    _bindAround();
    _binder.bind(value);
    _declareAround();
    return _variableType(_infer(value, TypeId.unknown));
  }

  /// The type of the variable that a parameter in the header of a class with
  /// this default [value] declares.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.13/primary-constructors/feature-specification.md#L945-L958)
  TypeId _declaredByDefault(Node value) {
    final top = _program.headers.objectOrNull;
    if (value.isNone) return top;
    // It knows none of the other parameters.
    _binder.bind(value);
    final type = _infer(value, TypeId.unknown);
    return _subtypes.isNull(type) ? top : type;
  }

  void _inferFunction(FunctionParts parts) {
    final list = parts.parameters(_tree), modifiers = parts.modifiers(_tree);
    _binder.bindDefaults(list);
    _binder.bindParameters(list);
    _binder.bind(parts.body(_tree));
    final type = _program.members.typeOf(_owner);
    if (modifiers.has(.getter)) {
      _functionBody(parts.body(_tree), modifiers, type);
    } else if (modifiers.has(.setter)) {
      _parameterDefaults(list, [type], const []);
      _functionBody(parts.body(_tree), modifiers, TypeId.voidType);
    } else {
      final own = _types.instantiate(
        type,
        _program.headers.thisArguments(_owner),
      );
      final shape = _types.shapeOf(own);
      final body = parts.body(_tree);
      _declareParameters(
        list,
        shape,
        needsDefaults: !body.isNone && _tree.kind(body) != .noBody,
      );
      _functionBody(parts.body(_tree), modifiers, shape.result);
    }
  }

  void _declareParameters(
    Place list,
    FunctionShape shape, {
    required bool needsDefaults,
  }) => _parameterDefaults(
    list,
    [for (var i = 0; i < shape.positionalCount; i++) shape.positional(i)],
    [for (var i = 0; i < shape.namedCount; i++) shape.named(i)],
    needsDefaults: needsDefaults,
  );

  TypeId _inferEnumConstant(Node node) {
    final parts = _tree.rightPlace(node), name = _tree.nodeAt(parts, 0);
    final arguments = Arguments(_tree.placeAt(parts, 1));
    final owner = _declarations.ownerOf(_owner);
    final values = arguments.place == .none
        ? Place.none
        : arguments.values(_tree);
    final types = arguments.place == .none
        ? Place.none
        : arguments.types(_tree);
    _binder.bindAll(values);
    final constructor = _constructorType(
      node,
      owner,
      name.isNone ? .unnamed : NameId(name.index),
      types == .none ? null : _reader.readAll(types),
    );
    final id = body.meaning(node).declaration;
    if (_declarations.kind(id) == .constructor &&
        _declarations.modifiers(id).has(.factory)) {
      _fail(node, 'A factory makes no value of an enum.');
    }
    final type = _applied(node, constructor, _all(values), TypeId.unknown);
    body.setType(node, type);
    return type;
  }

  // Variables of a class.

  /// The parameters in the header of the class around, which its variables can
  /// be made of.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.13/primary-constructors/feature-specification.md#L720-L790)
  Place _parametersAround() {
    final owner = _declarations.ownerOf(_owner);
    final modifiers = _declarations.modifiers(_owner);
    if (!_declarations.kind(owner).isClass || _declarations.isStatic(_owner)) {
      return .none;
    }
    final parts = ClassParts(_tree.rightPlace(_declarations.nodeOf(owner)));
    final primary = parts.primary(_tree);
    if (primary.isNone || modifiers.has(.late)) return .none;
    return ConstructorParts(_tree.rightPlace(primary)).parameters(_tree);
  }

  void _bindAround() => _binder.bindParameters(_parametersAround());

  void _declareAround() {
    final list = _parametersAround();
    if (list == .none) return;
    final owner = _declarations.ownerOf(_owner);
    var id = DeclarationId(owner.index + 1);
    while (_declarations.kind(id) != .constructor ||
        !_declarations.modifiers(id).has(.primary)) {
      id = DeclarationId(_declarations.endOf(id));
    }
    for (final parameter in _all(list)) {
      final parts = ParameterParts(_tree.rightPlace(parameter));
      final type = parts.type(_tree);
      final written = type.isNone
          ? _parameterIn(id, list, parameter)
          : _reader.read(type);
      final local = _locals.meaning(parameter);
      body.setMeaning(parameter, Meaning.of(.local, local.index));
      _flow.declare(local, written, isInitialized: true, modifiers: .isFinal);
    }
  }

  /// The type that the constructor [id] says its [parameter] has.
  TypeId _parameterIn(DeclarationId id, Place list, Node parameter) {
    final shape = _types.shapeOf(_program.members.typeOf(id));
    final own = ParameterParts(_tree.rightPlace(parameter)).modifiers(_tree);
    if (own.has(.named)) {
      final name = _reader.argumentName(_tree.leftName(parameter), own);
      return shape.named(shape.indexOf(name)).type;
    }
    return shape.positional(_all(list).indexOf(parameter));
  }
}
