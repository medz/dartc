part of '../inference.dart';

extension on Inference {
  /// The type of an expression with selectors. If one of them ends it early
  /// where its target is null, the type has null, too.
  TypeId _selected(Node node, TypeId context) {
    final around = _shorted;
    _shorted = null;
    var type = _inShorthand(node, context, () => _selector(node, context));
    if (_shorted case final shorted?) {
      _leaveIfNever(type);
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
      .constant when _startsShorthand(node) => _inConstant(
        () => _target(_tree.leftNode(node)),
      ),
      _ => _infer(node, TypeId.unknown),
    };
    if (type == TypeId.voidType) _fail(node, Inference._noValue);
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
        return _element(node, left, isAware: kind == .nullElement);
      case .call:
        return _call(node, left, context);
      case .notNull:
        final own = _isChain(left)
            ? _selectorIn(left, _types.nullable(context))
            : _startsShorthand(left)
            ? _target(left)
            : _use(left, _types.nullable(context));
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
    final isNull = _passNull(_slot, type), shorted = _shorted;
    _shorted = shorted == null ? isNull : _flow.join(shorted, isNull);
    return _subtypes.nonNull(type);
  }

  /// Goes on with the value of [type] in [slot] where that is not null. Returns
  /// what is known where it is.
  FlowState _passNull(int slot, TypeId type) {
    final before = _flow.now, nonNull = _subtypes.nonNull(type);
    _promote(slot, nonNull, type);
    _leaveIfNever(nonNull);
    return _canBeNull(type) ? before : before.unreachable;
  }

  /// Nothing is reached any more behind a value of [type] if it has none.
  void _leaveIfNever(TypeId type) {
    if (_subtypes.isBottom(type)) _flow.now = _flow.now.unreachable;
  }

  TypeId _property(Node node, Node left, Kind kind) {
    final name = _tree.rightName(node);
    if (_staticProperty(node, left, name) case final type?) return type;
    final isAware = kind == .nullProperty;
    if (_extended(left, isAware: isAware) case final extension?) {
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
    if (_namedType(left) case final type? when _hasStatics(type.id)) {
      if (type.arguments != null && _staticIn(type.id, name, .get) != .none) {
        _fail(node, 'type arguments are not allowed before a static member');
      }
      if (_declarations.kind(type.id) == .alias) {
        body.setMeaning(left, Meaning.of(.static, type.id.index));
      }
      return _staticValue(node, type.id, type.arguments, name);
    }
    if (_tree.kind(left) != .name) return null;
    final isPrefix =
        _locals.meaning(left) == .none &&
        _meaningOf(left, _tree.leftName(left), .get).kind == .prefix;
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
    return _readMember(node, member, slot);
  }

  /// The type of the [member] that is read of the value in [slot].
  TypeId _readMember(Node node, Member member, int slot) {
    body.setMeaning(node, Meaning.member(member));
    _slot = Flow.noSlot;
    if (slot != Flow.noSlot &&
        member.kind == .instance &&
        _program.promotable.contains(member.id)) {
      _slot = _flow.property(slot, member.id);
      return _flow.typeOf(_slot, member.type);
    }
    return member.type;
  }

  /// What a [name] alone calls that is no static declaration: a member of the
  /// extension around, or else one of `this`.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.7/static-extension-methods/feature-specification.md#L363)
  Member _findOwn(Node node, NameId name, Slot slot) {
    if (!_hasThis) {
      _fail(node, "no name '${_names.text(name)}' here");
    }
    final owner = _declarations.ownerOf(_owner);
    if (_declarations.kind(owner) == .extension) {
      final (first, count) = _program.headers.variablesOf(owner);
      final member = _program.lookup.memberOf(
        owner,
        [
          for (var i = 0; i < count; i++)
            _types.variable(VariableId(first.index + i)),
        ],
        name,
        slot,
        _library,
      );
      if (member.kind.isFound) return member;
    }
    return _find(node, _thisType, name, slot);
  }

  Member _find(Node node, TypeId target, NameId name, Slot slot) {
    final member = _program.lookup.find(target, name, slot, _file);
    if (!member.kind.isFound) {
      final text = _names.text(name), isAlone = _tree.kind(node) == .name;
      _fail(
        node,
        isAlone
            ? "no name '$text' here"
            : "no member '$text' on ${_text(target)}",
      );
    }
    return member;
  }

  /// Whether the superclass of [type] has instances of its own, so that it
  /// has bodies for all members.
  bool _isForwarded(ClassId type) =>
      _program.headers.mixinsOf(type).isEmpty &&
      !_declarations.isAbstractClass(
        _types.classOf(_program.headers.superclassOf(type)),
      );

  /// The member [name] of the classes above.
  Member _above(Node node, NameId name, Slot slot) {
    final owner = ClassId(_declarations.ownerOf(_owner).index);
    final key = _declarations.keyOf(name, _library, slot);
    final (id, type) = _program.members.findSuper(owner, key);
    if (id == .none) {
      _fail(node, "superclass has no member '${_names.text(name)}'");
    }
    if (_declarations.kind(owner) != .mixin &&
        _declarations.isAbstract(id) &&
        !_isForwarded(owner)) {
      _fail(node, "'${_names.text(name)}' is abstract in the superclass");
    }
    return Member(.instance, type, id: id);
  }

  TypeId _element(Node node, Node left, {required bool isAware}) {
    final index = _tree.rightNode(node);
    if (_extended(left, isAware: isAware) case final extension?) {
      if (isAware) _aware(_types.nullable(extension.type));
      final type = _extensionMember(node, extension, .indexGet, .get);
      return _applied(node, type, [index], TypeId.unknown);
    }
    final target = _receiver(left, isAware: isAware);
    final member = _isSuper(left)
        ? _above(node, .indexGet, .get)
        : _find(node, target, .indexGet, .get);
    body.setMeaning(node, Meaning.member(member));
    if (_types.kind(member.type) != .function) {
      _use(index, TypeId.unknown);
      return member.type;
    }
    return _applied(node, member.type, [index], TypeId.unknown);
  }

  TypeId _instantiated(Node node, Node left) {
    if (_namedType(left) != null) {
      final arguments = _reader.readAll(_tree.rightPlace(node));
      _target(left);
      _setArguments(node, arguments);
      return _core('Type');
    }
    if (_constructorOf(left) != null) _failGeneric(node);
    var type = _target(left);
    if (_types.kind(_program.lookup.interfaceOf(type)) != .function) {
      final member = _find(node, type, .call, .get);
      body.setMeaning(node, Meaning.member(member));
      type = member.type;
    }
    type = _program.lookup.interfaceOf(type);
    final arguments = _reader.readAll(_tree.rightPlace(node));
    final count = _types.kind(type) == .function
        ? _types.shapeOf(type).variableCount
        : 0;
    if (arguments.length != count) {
      _fail(node, 'expected $count type arguments');
    }
    _requireBounds(node, type, arguments);
    _setArguments(node, arguments);
    return _types.instantiate(type, arguments);
  }

  // Extensions by their names.

  /// The extension that [node] applies to a value, as in `E(value)`. If what
  /// is behind it [isAware] of null, that is only used if there is a value.
  ({DeclarationId id, List<TypeId> arguments, TypeId type})? _extended(
    Node node, {
    bool isAware = false,
  }) {
    if (_tree.kind(node) != .call) return null;
    final named = _namedType(_tree.leftNode(node));
    if (named == null || _declarations.kind(named.id) != .extension) {
      return null;
    }
    final parts = Arguments(_tree.rightPlace(node));
    final headers = _program.headers, types = parts.types(_tree);
    final value = _tree.itemNode(parts.values(_tree), 0);
    final written = types == .none ? null : _reader.readAll(types);
    final (first, count) = headers.variablesOf(named.id);
    final on = headers.extendedBy(named.id);
    final context = _types.substitute(
      on,
      first,
      written ?? List.filled(count, TypeId.unknown),
    );
    final type = _use(value, context);
    final arguments =
        written ??
        _program.lookup.argumentsFor(named.id, type) ??
        _program.lookup.argumentsFor(named.id, _subtypes.nonNull(type)) ??
        headers.defaultsOf(named.id);
    _setArguments(node, arguments);
    body.setMeaning(node, Meaning.of(.static, named.id.index));
    final target = _types.substitute(on, first, arguments);
    body.setType(node, target);
    final own = isAware ? _subtypes.nonNull(type) : type;
    _coerce(value, own, target);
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
      _fail(node, "extension has no member '${_names.text(name)}'");
    }
    body.setMeaning(node, Meaning.member(member));
    _slot = Flow.noSlot;
    return member.type;
  }

  // Cascades.

  TypeId _cascade(Node node, TypeId context) {
    final own = _use(_tree.leftNode(node), context), slot = _slot;
    final isAware = _tree.kind(node) == .nullCascade;
    final type = isAware ? _subtypes.nonNull(own) : own;
    final isNull = isAware ? _passNull(slot, own) : null;
    _cascades.add(_Cascade(type, slot));
    final sections = _tree.rightPlace(node);
    for (var i = 0; i < _tree.count(sections); i++) {
      _infer(_tree.itemNode(sections, i), TypeId.unknown);
    }
    _cascades.removeLast();
    if (isNull != null) _flow.now = _flow.join(_flow.now, isNull);
    return own;
  }

  TypeId _cascadeTarget() {
    final _Cascade(:type, :slot) = _cascades.last;
    _slot = slot;
    return type;
  }
}
