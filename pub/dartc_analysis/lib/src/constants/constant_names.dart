part of 'constant_expressions.dart';

/// What names and calls stand for.
extension ConstantNames on ConstantExpressions {
  ConstantId _name(Node node) {
    final meaning = _body.meaning(node);
    switch (meaning.kind) {
      case .local:
        final value =
            locals[meaning.local] ?? (_isOpen ? ConstantId.unknown : null);
        final canUse = !_isContext || constantLocals.contains(meaning.local);
        if (value == null || !canUse) _failFor(node);
        return value;
      case .variable:
        final type = _inside(_types.variable(meaning.variable));
        if (!_types.isOpen(type)) return _typeLiteral(type);
        if (_isOpen && !_isContext) return .unknown;
        _fail(node, 'a constant cannot use a type parameter');
      case .static:
        return _static(node, meaning.declaration);
      default:
        _failFor(node);
    }
  }

  /// A type or a function with type arguments.
  ConstantId _instantiated(Node node, Node left) {
    if (_typeNamed(node) case final type when type != .none) {
      return _typeLiteral(type);
    }
    final value = valueOf(left);
    if (value == .unknown) return value;
    return _withTypes(node, value, _body.arguments(node)) ?? _failFor(node);
  }

  /// [value], which is the one of [node], as the function without type
  /// parameters that is wanted there.
  ConstantId _specialized(Node node, ConstantId value) {
    final types = _body.instantiation(node);
    if (value == .unknown || types.isEmpty) return value;
    return _withTypes(node, value, types) ?? value;
  }

  /// The function [value] with the type arguments [types], or null if it is
  /// none that takes some.
  ConstantId? _withTypes(Node node, ConstantId value, List<TypeId> types) {
    // In a constructor, a type parameter of the class is known at its call.
    if (_isOpen && !_isContext && types.any((t) => _types.isOpen(_inside(t)))) {
      return .unknown;
    }
    final arguments = [for (final type in types) _constantType(node, type)];
    switch (_constants.kind(value)) {
      case .function when _constants.argumentsOf(value).isEmpty:
        return _constants.applied(value, arguments);
      case .constructor when _constants.isOpen(value):
        final alias = _constants.aliasOf(value);
        return _constants.constructor(
          _constants.nameOf(value),
          _program.headers.typeOf(
            alias == .none ? _types.classOf(_constants.typeOf(value)) : alias,
            arguments,
          ),
          isOpen: false,
          alias: alias,
        );
      default:
        return null;
    }
  }

  ConstantId _typeLiteral(TypeId type) => _constants.type(
    _program.algebra.canonical.normalize(_program.members.erased(type)),
  );

  /// The type that a name with type arguments stands for, or none.
  TypeId _typeNamed(Node node) {
    final id = _body.meaning(_tree.leftNode(node)).declaration;
    final isType =
        _declarations.kind(id).isClass || _declarations.kind(id) == .alias;
    return isType
        ? _program.headers.typeOf(id, _body.arguments(node))
        : TypeId.none;
  }

  ConstantId _static(Node node, DeclarationId id) {
    if (_isDeferred(node)) {
      _fail(node, 'a constant cannot use a deferred library');
    }
    final kind = _declarations.kind(id);
    switch (kind) {
      case .constant || .enumValues:
      case .variable when _declarations.modifiers(id).has(.isConst):
        // Without a use of its value it can also be the constant around.
        return _isPotential ? .unknown : _values.of(id);
      case .function when _declarations.isMethod(id):
        return _constants.function(id);
      case .none || .constructor:
        return _tornOff(node);
      case _ when kind == .alias || kind.isClass:
        return _typeLiteral(_program.headers.typeWithDefaults(id));
      default:
        _failFor(node);
    }
  }

  /// A type argument of a constant, which has no type parameters in it.
  TypeId _constantType(Node node, TypeId type) {
    final own = _inside(type);
    if (_types.isOpen(own)) {
      _fail(node, 'a constant cannot use a type parameter');
    }
    return _program.algebra.canonical.normalize(_program.members.erased(own));
  }

  /// A constructor as a function.
  ConstantId _tornOff(Node node) {
    final type = _body.type(node);
    if (_types.kind(type) != .function) _failFor(node);
    final shape = _types.shapeOf(type), result = shape.result;
    final isOpen = shape.variableCount > 0;
    final owner = _types.classOf(result);
    final name = switch (_tree.kind(node)) {
      .property => _tree.rightName(node),
      .shorthand => _tree.leftName(node),
      _ => NameId.unnamed,
    };
    final alias = isOpen ? _aliasIn(node) : DeclarationId.none;
    return _constants.constructor(
      name,
      alias: alias,
      isOpen
          ? _program.headers.thisType(owner)
          : _types.interface(owner, [
              for (final type in _types.arguments(result))
                _constantType(node, type),
            ]),
      isOpen: isOpen,
    );
  }

  /// The alias that names the class of a constructor and is not only another
  /// name of it, or none.
  DeclarationId _aliasIn(Node node) {
    if (_tree.kind(node) != .property) return .none;
    final id = _body.meaning(_tree.leftNode(node)).declaration;
    if (_declarations.kind(id) != .alias) return .none;
    final headers = _program.headers, type = headers.thisType(id);
    final (first, count) = headers.variablesOf(id);
    final own = headers.variablesOf(_types.classOf(type)).$1;
    final given = headers.thisArguments(id);
    var isName = _sameTypes(_types.arguments(type), given);
    for (var i = 0; i < count && isName; i++) {
      final bound = _types.boundOf(VariableId(own.index + i));
      isName =
          _program.algebra.canonical.normalize(
            _types.substitute(bound, own, given),
          ) ==
          _program.algebra.canonical.normalize(
            _types.boundOf(VariableId(first.index + i)),
          );
    }
    return isName ? .none : id;
  }

  static bool _sameTypes(List<TypeId> a, List<TypeId> b) =>
      a.length == b.length &&
      [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((same) => same);

  bool _defers(NameId prefix) =>
      _program.scopes.prefixIn(_file, prefix)?.defers(prefix) ?? false;

  /// Whether a prefix of a library that is loaded later is in front of [node].
  bool _isDeferred(Node node) {
    final left = _tree.leftNode(node);
    switch (_tree.kind(node)) {
      case .property when _tree.kind(left) == .name:
        return _body.meaning(left) == Meaning.none &&
            _defers(_tree.leftName(left));
      case .property || .instantiate || .create || .call:
        return _isDeferred(left);
      case .constructorName when _tree.kind(left) == .prefixedType:
        return _defers(NameId(_tree.field(_tree.leftPlace(left), 0)));
      default:
        return false;
    }
  }

  ConstantId _property(Node node, Node left) {
    final kind = _body.meaning(node).kind;
    if (kind == .static) return _static(node, _body.meaning(node).declaration);
    if (_program.names.text(_tree.rightName(node)) != 'length' ||
        kind == .extension) {
      _failFor(node);
    }
    final value = valueOf(left);
    if (value == .unknown) return value;
    if (value == .nullValue && _tree.kind(node) == .nullProperty) return value;
    return _made(
      node,
      _constants.kind(value) == .text
          ? _constants.integer(_constants.textOf(value).length)
          : .none,
    );
  }

  // Calls.

  ConstantId _call(Node node, Node left) {
    final values = Arguments(_tree.rightPlace(node)).values(_tree);
    if (_body.meaning(node).kind == .static) return create(node, values);
    final called = _body.meaning(left);
    final isIdentical =
        called.kind == .static &&
        _declarations.libraryOf(called.declaration) ==
            _program.libraries.core &&
        _program.names.text(_declarations.name(called.declaration)) ==
            'identical';
    if (!isIdentical) _failFor(node);
    final arguments = given(values).positional;
    return arguments.contains(ConstantId.unknown)
        ? .unknown
        : .ofBool(arguments.first == arguments.last);
  }

  /// The values of the arguments in [list].
  Given given(Place list) {
    final positional = <ConstantId>[], named = <NameId, ConstantId>{};
    for (var i = 0; i < _tree.count(list); i++) {
      final node = _tree.itemNode(list, i);
      if (_tree.kind(node) == .named) {
        named[_tree.leftName(node)] = valueOf(_tree.rightNode(node));
      } else {
        positional.add(valueOf(node));
      }
    }
    return (positional: positional, named: named);
  }

  /// The instance that the constructor makes that is called by [node] with the
  /// arguments in [list].
  ConstantId create(Node node, Place list, {DeclarationId enumValue = .none}) {
    if (!_isContext) _failFor(node);
    if (_isDeferred(node)) {
      _fail(node, 'a constant cannot use a deferred library');
    }
    final type = _body.type(node);
    final id = _body.meaning(node).declaration;
    _requireConstant(node, type, id);
    if (_types.isOpen(_inside(type))) _constantType(node, type);
    final arguments = given(list);
    if (arguments.positional.contains(ConstantId.unknown) ||
        arguments.named.values.contains(ConstantId.unknown)) {
      return .unknown;
    }
    // What is wrong in the constructor itself is told there.
    if (id != .none) _values.bodyOf(id);
    try {
      return _values.create(
        _program.algebra.canonical.normalize(_inside(type)),
        id,
        arguments,
        enumValue: enumValue,
      );
    } on ProgramFailure catch (failure) {
      _fail(node, failure.message);
    }
  }

  void _requireConstant(Node node, TypeId type, DeclarationId id) {
    final members = _program.members, owner = _types.classOf(type);
    final canMake = id == .none
        ? _declarations.kind(owner) == .enumeration ||
              members.isConst(owner, .unnamed, _library)
        : members.isConstant(id) &&
              (_declarations.ownerOf(id) == owner ||
                  !members.mixesFields(owner));
    if (!canMake) _fail(node, 'constructor is not const');
  }
}
