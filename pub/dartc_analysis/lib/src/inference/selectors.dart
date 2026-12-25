part of '../inference.dart';

extension on Inference {
  /// The type of an expression with selectors. If one of them ends it early
  /// where its target is null, the type has null, too.
  TypeId _selected(Node node, TypeId context) {
    final around = _shorted;
    _shorted = null;
    var type = _inShorthand(node, context, () => _selector(node, context));
    if (_shorted case final shorted?) {
      type = _types.nullable(type);
      _flow.now = _flow.join(_flow.now, shorted);
      _flow.forgetCondition();
      _slot = Flow.noSlot;
    }
    _shorted = around;
    return type;
  }

  /// The type of a target, which is a part of the same chain of selectors.
  TypeId _target(Node node) {
    final type = switch (_tree.kind(node)) {
      .property ||
      .nullProperty ||
      .element ||
      .nullElement ||
      .call ||
      .notNull ||
      .instantiate => _selector(node, TypeId.unknown),
      .shorthand => _shorthand(node),
      _ => _infer(node, TypeId.unknown),
    };
    body.setType(node, type);
    if (!_Expressions._hasSlot(_tree.kind(node))) _slot = Flow.noSlot;
    _flow.forgetCondition();
    return type;
  }

  TypeId _selector(Node node, TypeId context) {
    final left = _tree.leftNode(node), kind = _tree.kind(node);
    switch (kind) {
      case .property || .nullProperty:
        return _property(node, left, kind);
      case .element || .nullElement:
        final target = _receiver(left, isAware: kind == .nullElement);
        return _index(node, target, _tree.rightNode(node));
      case .call:
        return _call(node, left, context);
      case .notNull:
        final own = _isChain(left)
            ? _selectorIn(left, _types.nullable(context))
            : _infer(left, _types.nullable(context));
        final type = _subtypes.nonNull(own);
        _promote(_slot, type, own);
        return type;
      case .instantiate:
        return _instantiated(node, left);
      default:
        throw StateError('$kind selects nothing.');
    }
  }

  bool _isChain(Node node) => switch (_tree.kind(node)) {
    .property ||
    .nullProperty ||
    .element ||
    .nullElement ||
    .call ||
    .notNull ||
    .instantiate => true,
    _ => false,
  };

  TypeId _selectorIn(Node node, TypeId context) {
    final type = _selector(node, context);
    body.setType(node, type);
    if (!_Expressions._hasSlot(_tree.kind(node))) _slot = Flow.noSlot;
    return type;
  }

  /// The type of a target, without null if the selector behind it [isAware]
  /// of that.
  TypeId _receiver(Node node, {required bool isAware}) {
    final type = _target(node);
    return isAware ? _aware(type) : type;
  }

  TypeId _aware(TypeId type) {
    final nonNull = _subtypes.nonNull(type), before = _flow.now;
    final shorted = _subtypes.isNullable(type) ? before : before.unreachable;
    _shorted = _shorted == null ? shorted : _flow.join(_shorted!, shorted);
    _promote(_slot, nonNull, type);
    return nonNull;
  }

  TypeId _property(Node node, Node left, Kind kind) {
    final name = _tree.rightName(node);
    if (_staticProperty(node, left, name) case final type?) return type;
    final isAware = kind == .nullProperty;
    if (_extended(left) case final extension?) {
      if (isAware) _aware(_types.nullable(extension.type));
      return _extensionMember(node, extension, name, .get);
    }
    final target = _receiver(left, isAware: isAware);
    return _memberOf(node, target, _slot, name, isSuper: _isSuper(left));
  }

  bool _isSuper(Node node) => _tree.kind(node) == .superExpression;

  /// The type of a property that belongs to no value, or null if it belongs to
  /// one.
  TypeId? _staticProperty(Node node, Node left, NameId name) {
    if (_namedType(left) case final type?) {
      return _staticValue(node, type.id, type.arguments, name);
    }
    if (_tree.kind(left) != .name) return null;
    final isPrefix =
        _locals.meaning(left) == .none &&
        _meaningOf(_tree.leftName(left), .get).kind == .prefix;
    if (!isPrefix) return null;
    final id = _behindPrefix(node, .get);
    if (id == .none) {
      // Loads the library of the prefix.
      return _types.function(_future(TypeId.dynamicType));
    }
    body.setMeaning(node, Meaning.of(.static, id.index));
    return _valueOf(node, id);
  }

  /// The type of the member [name] of a value of [target] in [slot].
  TypeId _memberOf(
    Node node,
    TypeId target,
    int slot,
    NameId name, {
    bool isSuper = false,
  }) {
    final member = isSuper
        ? _above(node, name, .get)
        : _find(node, target, name, .get);
    body.setMeaning(node, Meaning.member(member));
    if (member.arguments.isNotEmpty) body.setArguments(node, member.arguments);
    _slot = Flow.noSlot;
    if (slot != Flow.noSlot &&
        member.kind == .instance &&
        _program.promotable.contains(member.id)) {
      _slot = _flow.property(slot, member.id);
      return _flow.typeOf(_slot, member.type);
    }
    return member.type;
  }

  Member _find(Node node, TypeId target, NameId name, Slot slot) {
    final member = _program.lookup.find(target, name, slot, _library);
    if (!member.kind.isFound) {
      _fail(node, "There is no member '${_names.text(name)}'.");
    }
    return member;
  }

  /// The member [name] of the classes above.
  Member _above(Node node, NameId name, Slot slot) {
    final owner = _declarations.ownerOf(_owner), headers = _program.headers;
    final type = ClassId(owner.index);
    for (final above in [
      ...headers.mixinsOf(type).reversed,
      if (headers.superclassOf(type) != TypeId.none) headers.superclassOf(type),
      ...headers.interfacesOf(type),
    ]) {
      final member = _program.lookup.find(above, name, slot, _library);
      if (member.kind == .instance) return member;
    }
    _fail(node, "There is no member '${_names.text(name)}' above.");
  }

  TypeId _index(Node node, TypeId target, Node index) {
    if (_extended(_tree.leftNode(node)) case final extension?) {
      final type = _extensionMember(node, extension, .indexGet, .get);
      return _applied(node, type, [index], TypeId.unknown);
    }
    final member = _isSuper(_tree.leftNode(node))
        ? _above(node, .indexGet, .get)
        : _find(node, target, .indexGet, .get);
    body.setMeaning(node, Meaning.member(member));
    return _applied(node, member.type, [index], TypeId.unknown);
  }

  TypeId _instantiated(Node node, Node left) {
    if (_namedType(left) != null) {
      _reader.readAll(_tree.rightPlace(node));
      return _core('Type');
    }
    var type = _target(left);
    final call = _callOf(type, _core('Function'));
    if (call != TypeId.none) type = call;
    final arguments = _reader.readAll(_tree.rightPlace(node));
    body.setArguments(node, arguments);
    return _types.instantiate(type, arguments);
  }

  // Extensions by their names.

  /// The extension that [node] applies to a value, as in `E(value)`.
  ({DeclarationId id, List<TypeId> arguments, TypeId type})? _extended(
    Node node,
  ) {
    if (_tree.kind(node) != .call) return null;
    final named = _namedType(_tree.leftNode(node));
    if (named == null || _declarations.kind(named.id) != .extension) {
      return null;
    }
    final parts = Arguments(_tree.rightPlace(node));
    final headers = _program.headers, types = parts.types(_tree);
    final value = _tree.itemNode(parts.values(_tree), 0);
    final written = types == .none ? null : _reader.readAll(types);
    final (first, _) = headers.variablesOf(named.id);
    final on = headers.extendedBy(named.id);
    final context = written == null
        ? headers.variablesOf(named.id).$2 == 0
              ? on
              : TypeId.unknown
        : _types.substitute(on, first, written);
    final type = _infer(value, context);
    final arguments =
        written ??
        _program.lookup.argumentsFor(named.id, type) ??
        _program.lookup.argumentsFor(named.id, _subtypes.nonNull(type)) ??
        headers.defaultsOf(named.id);
    body.setArguments(node, arguments);
    body.setType(node, _types.substitute(on, first, arguments));
    return (id: named.id, arguments: arguments, type: type);
  }

  TypeId _extensionMember(
    Node node,
    ({DeclarationId id, List<TypeId> arguments, TypeId type}) extension,
    NameId name,
    Slot slot,
  ) {
    final member = _program.lookup.memberOf(
      extension.id,
      extension.arguments,
      name,
      slot,
      _library,
    );
    if (!member.kind.isFound) {
      _fail(node, "The extension has no member '${_names.text(name)}'.");
    }
    body.setMeaning(node, Meaning.member(member));
    body.setArguments(node, member.arguments);
    _slot = Flow.noSlot;
    return member.type;
  }

  // Cascades.

  TypeId _cascade(Node node, TypeId context) {
    final own = _infer(_tree.leftNode(node), context), slot = _slot;
    final isAware = _tree.kind(node) == .nullCascade, before = _flow.now;
    final type = isAware ? _subtypes.nonNull(own) : own;
    if (isAware) _promote(slot, type, own);
    _cascades.add((type: type, slot: slot));
    final sections = _tree.rightPlace(node);
    for (var i = 0; i < _tree.count(sections); i++) {
      _infer(_tree.itemNode(sections, i), TypeId.unknown);
    }
    _cascades.removeLast();
    if (isAware) _flow.now = _flow.join(_flow.now, before);
    return own;
  }

  TypeId _cascadeTarget() {
    final (:type, :slot) = _cascades.last;
    _slot = slot;
    return type;
  }
}
