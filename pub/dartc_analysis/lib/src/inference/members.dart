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
    return body..pack();
  }

  /// The type of a variable without one, by its value.
  TypeId initialType() {
    final node = _declarations.nodeOf(_owner), kind = _tree.kind(node);
    _function = _Function(modifiers: .none, wanted: TypeId.unknown);
    if (kind == .enumConstant) return _inferEnumConstant(node);
    final value = kind == .parameter
        ? ParameterParts(_tree.rightPlace(node)).byDefault(_tree)
        : _tree.rightNode(node);
    if (value.isNone) return TypeId.dynamicType;
    // The default value of a parameter knows none of the others.
    if (kind != .parameter) _bindAround();
    _binder.bind(value);
    if (kind != .parameter) _declareAround();
    return _variableType(_infer(value, TypeId.unknown));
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
      _declareParameters(list, shape);
      _functionBody(parts.body(_tree), modifiers, shape.result);
    }
  }

  void _declareParameters(Place list, FunctionShape shape) =>
      _parameterDefaults(
        list,
        [for (var i = 0; i < shape.positionalCount; i++) shape.positional(i)],
        [for (var i = 0; i < shape.namedCount; i++) shape.named(i)],
      );

  // Constructors.

  void _inferConstructor(ConstructorParts parts) {
    final list = parts.parameters(_tree),
        initializers = parts.initializers(_tree);
    final owner = ClassId(_declarations.ownerOf(_owner).index);
    final isPrimary = parts.modifiers(_tree).has(.primary);
    final bodies = isPrimary ? _primaryBodies(owner) : const <Node>[];
    _binder.bindDefaults(list);
    _binder.within(() {
      _binder.bindParameters(list);
      _bindInitializers(initializers);
      for (final other in bodies) {
        _bindInitializers(_tree.leftPlace(other));
      }
    });
    _binder.within(() {
      _binder.bindOwnParameters(list);
      _binder.bind(parts.body(_tree));
      for (final other in bodies) {
        _binder.bind(_tree.rightNode(other));
      }
    });
    _declareParameters(list, _types.shapeOf(_program.members.typeOf(_owner)));
    final target = parts.target(_tree);
    if (!target.isNone) return;
    _inferInitializers(owner, initializers);
    for (final other in bodies) {
      _inferInitializers(owner, _tree.leftPlace(other));
    }
    for (final node in [
      parts.body(_tree),
      for (final other in bodies) _tree.rightNode(other),
    ]) {
      final isFactory = parts.modifiers(_tree).has(.factory);
      final wanted = isFactory
          ? _program.headers.thisType(owner)
          : TypeId.voidType;
      if (!node.isNone) _functionBody(node, parts.modifiers(_tree), wanted);
    }
  }

  /// The `this` parts in the body of a class whose header is a constructor.
  List<Node> _primaryBodies(DeclarationId owner) {
    final parts = ClassParts(_tree.rightPlace(_declarations.nodeOf(owner)));
    return [
      for (final member in _all(parts.members(_tree)))
        if (_tree.kind(member) == .primaryBody) member,
    ];
  }

  void _bindInitializers(Place initializers) {
    for (final node in _all(initializers)) {
      switch (_tree.kind(node)) {
        case .fieldInitializer:
          _binder.bind(_tree.rightNode(node));
        case .superInitializer || .thisInitializer:
          final arguments = Arguments(_tree.rightPlace(node));
          _binder.bindAll(arguments.values(_tree));
        default:
          _binder.bind(node);
      }
    }
  }

  void _inferInitializers(ClassId owner, Place initializers) {
    for (final node in _all(initializers)) {
      switch (_tree.kind(node)) {
        case .fieldInitializer:
          final key = _declarations.keyOf(_tree.leftName(node), _library, .get);
          final field = _declarations.find(owner, key);
          if (field == .none) _fail(node, 'There is no such field.');
          _inferAs(_tree.rightNode(node), _program.members.typeOf(field));
        case .superInitializer || .thisInitializer:
          _inferForward(owner, node);
        case .asserting:
          _statement(node);
        default:
          _infer(node, TypeId.unknown);
      }
    }
  }

  void _inferForward(ClassId owner, Node node) {
    final isSuper = _tree.kind(node) == .superInitializer;
    final headers = _program.headers;
    final type = isSuper
        ? headers.superclassOf(owner)
        : headers.thisType(owner);
    var name = _tree.leftName(node);
    if (name == .none) name = .unnamed;
    final constructor = _constructorType(
      node,
      _types.classOf(type),
      name,
      _types.arguments(type),
    );
    final arguments = Arguments(_tree.rightPlace(node));
    _applied(node, constructor, _all(arguments.values(_tree)), TypeId.unknown);
  }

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
    return _applied(node, constructor, _all(values), TypeId.unknown);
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
      _flow.declare(_locals.meaning(parameter), written, isInitialized: true);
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
