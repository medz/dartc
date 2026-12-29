part of '../inference.dart';

/// What constructors do before their bodies.
extension on Inference {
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
    final target = parts.target(_tree);
    _declareParameters(
      list,
      _types.shapeOf(_program.members.typeOf(_owner)),
      needsDefaults: target.isNone && !parts.modifiers(_tree).has(.external),
    );
    if (!target.isNone) return _inferTarget(target);
    _fixParameters(list, isPrimary: isPrimary, isFixed: true);
    _inferInitializers(owner, initializers);
    for (final other in bodies) {
      _inferInitializers(owner, _tree.leftPlace(other));
    }
    _requireSuper(owner, parts, [
      ..._all(initializers),
      for (final other in bodies) ..._all(_tree.leftPlace(other)),
    ]);
    _fixParameters(list, isPrimary: isPrimary, isFixed: false);
    _hasThis = !parts.modifiers(_tree).has(.factory);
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

  /// Tells whether the parameters in [list] can not be set, as in front of the
  /// body those that stand for something else, and all in the header of a class.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.13/primary-constructors/feature-specification.md#L892-L894)
  void _fixParameters(
    Place list, {
    required bool isPrimary,
    required bool isFixed,
  }) {
    for (final node in _all(list)) {
      final parts = ParameterParts(_tree.rightPlace(node));
      final isOther = parts.modifiers(_tree).has(Modifiers.isThis | .isSuper);
      if (isPrimary || isOther) {
        _flow.fix(_locals.meaning(node), isFixed: isFixed);
      }
    }
  }

  /// The constructor that a factory only stands for.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L4631-L4792)
  void _inferTarget(Node target) {
    final (type, name) = _constructorName(target);
    final constructor = _constructorType(target, type.id, name, type.arguments);
    final wanted = _program.members.typeOf(_owner);
    final own = _specialized(target, constructor, wanted);
    if (!_subtypes.isSubtype(own, wanted)) {
      _fail(target, 'expected ${_text(wanted)}, found ${_text(own)}');
    }
    body.setType(target, own);
    _requireInstances(target, type.id);
    final id = ClassId(_classOf(type.id).index);
    if (_declarations.modifiers(_owner).has(.isConst) &&
        !_program.members.isConst(id, name, _library)) {
      _fail(target, 'constructor is not const');
    }
  }

  /// Requires that the constructor of [type] that [node] means can be asked for
  /// a new object: it is a factory, or its class can have instances.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L12328-L12332)
  void _requireInstances(Node node, DeclarationId type) {
    final id = body.meaning(node).declaration, owner = _classOf(type);
    if (_declarations.kind(id) == .constructor &&
        _declarations.modifiers(id).has(.factory)) {
      return;
    }
    if (_declarations.isAbstractClass(ClassId(owner.index))) {
      _fail(node, 'an abstract class cannot be instantiated');
    }
    if (_declarations.kind(owner) == .enumeration) {
      _fail(node, 'an enum cannot be instantiated');
    }
    if (_program.headers.isInMemoryOfC(ClassId(owner.index))) {
      _fail(node, 'a struct or union cannot be instantiated');
    }
  }

  /// The `this` parts in the body of a class whose header is a constructor.
  List<Node> _primaryBodies(DeclarationId owner) {
    final parts = ClassParts(_tree.rightPlace(_declarations.nodeOf(owner)));
    return [...parts.primaryBodies(_tree)];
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
          if (field == .none) _fail(node, 'no such field');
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
    if (isSuper) _requireMade(node, body.meaning(node).declaration);
    final arguments = _all(Arguments(_tree.rightPlace(node)).values(_tree));
    _applied(
      node,
      constructor,
      arguments,
      TypeId.unknown,
      forwarded: isSuper
          ? _forwarded(
              body.meaning(node).declaration,
              _types.shapeOf(constructor),
              arguments,
            )
          : null,
    );
  }

  /// What the parameters with `super.` are for in the constructor above of
  /// the type [shape].
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.17/super-parameters/feature-specification.md#L49-L95)
  _Forwarded _forwarded(
    DeclarationId superior,
    FunctionShape shape,
    List<Node> arguments,
  ) {
    final constructor = _declarations.nodeOf(_owner);
    final parts = ConstructorParts(_tree.rightPlace(constructor));
    final own = _types.shapeOf(_program.members.typeOf(_owner));
    var position = 0, positional = 0;
    final named = <NameId>{};
    for (final parameter in _all(parts.parameters(_tree))) {
      final parts = ParameterParts(_tree.rightPlace(parameter));
      final modifiers = parts.modifiers(_tree),
          name = _tree.leftName(parameter);
      final isNamed = modifiers.has(.named);
      final index = isNamed ? 0 : position++;
      if (!modifiers.has(.isSuper)) continue;
      final needsValue =
          modifiers.has(Modifiers.named | .optional) &&
          !modifiers.has(.isRequired) &&
          parts.byDefault(_tree).isNone;
      final TypeId type, above;
      final bool isOptional;
      if (isNamed) {
        final other = shape.indexOf(name);
        if (other < 0) {
          _fail(parameter, 'superclass constructor has no such parameter');
        }
        named.add(name);
        type = own.named(own.indexOf(name)).type;
        above = shape.named(other).type;
        isOptional = !shape.named(other).isRequired;
      } else {
        if (positional >= shape.positionalCount) {
          _fail(parameter, 'superclass constructor has no such parameter');
        }
        type = own.positional(index);
        isOptional = positional >= shape.required;
        above = shape.positional(positional++);
      }
      if (!_subtypes.isSubtype(type, above)) {
        _fail(parameter, 'expected ${_text(above)}');
      }
      if (needsValue && !_subtypes.isSubtype(TypeId.nullType, type)) {
        final isKnown =
            isOptional &&
            (!_subtypes.isSubtype(TypeId.nullType, above) ||
                _hasValue(superior, isNamed ? name : .none, positional - 1));
        if (!isKnown) {
          _fail(parameter, 'type ${_text(type)} needs an initial value');
        }
      }
    }
    for (final argument in arguments) {
      if (positional > 0 && _tree.kind(argument) != .named) {
        _fail(
          argument,
          'positional arguments cannot be combined with positional super parameters',
        );
      }
    }
    return _Forwarded(positional, named);
  }

  /// Whether a parameter of [constructor], which has [name] or is the one at
  /// [index], has a value where it is left out.
  bool _hasValue(DeclarationId constructor, NameId name, int index) {
    final tree = _declarations.fileOf(constructor).tree;
    final parts = ConstructorParts(
      tree.rightPlace(_declarations.nodeOf(constructor)),
    );
    final list = parts.parameters(tree);
    var position = 0;
    for (var i = 0; i < tree.count(list); i++) {
      final node = tree.itemNode(list, i);
      final own = ParameterParts(tree.rightPlace(node));
      final modifiers = own.modifiers(tree);
      final isMeant = modifiers.has(.named)
          ? _reader.argumentName(tree.leftName(node), modifiers) == name
          : position++ == index && name == .none;
      if (!isMeant) continue;
      return !own.byDefault(tree).isNone || modifiers.has(.isSuper);
    }
    return false;
  }

  /// Requires that the constructor [id] above makes no instance by itself.
  void _requireMade(Node node, DeclarationId id) {
    if (_declarations.modifiers(id).has(.factory)) {
      _fail(node, 'superclass constructor is a factory');
    }
  }

  /// Requires that the constructor above can be called without a word of it.
  void _requireSuper(
    ClassId owner,
    ConstructorParts parts,
    List<Node> initializers,
  ) {
    final isLast = initializers.any(
      (node) => switch (_tree.kind(node)) {
        .superInitializer || .thisInitializer => true,
        _ => false,
      },
    );
    if (isLast ||
        parts.modifiers(_tree).has(Modifiers.factory | .external) ||
        _declarations.kind(owner) != .classLike ||
        owner == _program.headers.object) {
      return;
    }
    final node = _declarations.nodeOf(_owner);
    final type = _program.headers.superclassOf(owner);
    final constructor = _program.members.constructorType(
      _types.classOf(type),
      .unnamed,
      _library,
    );
    if (constructor == TypeId.none) {
      _fail(node, 'superclass has no unnamed constructor');
    }
    final above = _types.classOf(type);
    final id = _program.members.constructorOf(above, .unnamed, _library);
    _requireMade(node, id);
    final (first, _) = _program.headers.variablesOf(above);
    final shape = _types.shapeOf(
      _types.substitute(constructor, first, _types.arguments(type)),
    );
    _pairs(node, const [], shape, _forwarded(id, shape, const []));
  }
}
