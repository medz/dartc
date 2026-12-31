part of '../inference.dart';

extension on Inference {
  /// What [name] means [at] this place, if no local has it. A member of the
  /// instance that is not declared around has no declaration there.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L15802-L15962)
  Meaning _meaningOf(Node at, NameId name, Slot slot) {
    if (_reader.innerVariable(name) case final variable?) {
      return Meaning.of(.variable, variable.index);
    }
    for (
      var owner = _owner;
      _declarations.kind(owner) != .library;
      owner = _declarations.ownerOf(owner)
    ) {
      if (_declarations.kind(owner).hasMembers) {
        final found = _declaredIn(owner, name, slot);
        if (found != Meaning.none) return found;
      }
      if (name == .wildcard) continue;
      if (_program.headers.variableOf(owner, name) case final variable?) {
        if (_reader.isOutside(variable)) _fail(at, TypeReader.noInstance);
        return Meaning.of(.variable, variable.index);
      }
    }
    final own = _declaredIn(_library.id, name, slot);
    if (own != Meaning.none) return own;
    if (_program.scopes.prefixIn(_file, name, at: (_file, at)) != null) {
      return Meaning.of(.prefix);
    }
    for (final next in _bothSlots(slot)) {
      final found = _program.scopes.findIn(
        _file,
        .none,
        name,
        slot: next,
        at: (_file, at),
      );
      if (found != .none) {
        return Meaning.of(.static, next == slot ? found.index : 0);
      }
    }
    return Meaning.of(.instance);
  }

  static List<Slot> _bothSlots(Slot slot) =>
      slot == .get ? const [Slot.get, Slot.set] : const [Slot.set, Slot.get];

  Meaning _declaredIn(DeclarationId owner, NameId name, Slot slot) {
    for (final next in _bothSlots(slot)) {
      final key = _declarations.keyOf(name, _library, next);
      final found = _declarations.find(owner, key);
      if (found == .none) continue;
      if (!_declarations.isStatic(found)) return Meaning.of(.instance);
      return Meaning.of(.static, next == slot ? found.index : 0);
    }
    return Meaning.none;
  }

  TypeId _name(Node node) {
    final local = _locals.meaning(node);
    if (local != .none) return _local(node, local);
    final name = _tree.leftName(node), meaning = _meaningOf(node, name, .get);
    switch (meaning.kind) {
      case .static:
        body.setMeaning(node, meaning);
        return _valueOf(node, meaning.declaration);
      case .instance:
        return _readMember(node, _findOwn(node, name, .get), Flow.self);
      case .variable:
        body.setMeaning(node, meaning);
        return _core('Type');
      default:
        _fail(node, 'a prefix is not a value');
    }
  }

  TypeId _local(Node node, LocalId local) {
    body.setMeaning(node, Meaning.of(.local, local.index));
    _slot = local.index;
    final type = _flow.typeOf(local.index, _declaredType(node, local));
    if (_flow.whyUnreadable(local) case final why?) _fail(node, why);
    if (_conditions[_flow.version(local.index)] case final known?
        when !_flow.isCaptured(local)) {
      _useCondition(known);
    }
    return type;
  }

  TypeId _declaredType(Node node, LocalId local) {
    if (_unshared.contains(local)) {
      _fail(node, 'not declared by all cases that share this body');
    }
    return _flow.declaredType(local) ??
        _fail(node, 'used before its declaration');
  }

  /// The type of the value of a declaration that belongs to no instance.
  TypeId _valueOf(Node node, DeclarationId id) {
    switch (_declarations.kind(id)) {
      case .function || .variable || .constant || .enumValues:
        return _program.members.typeOf(id);
      case .none:
        _fail(node, 'no getter with this name');
      case .extension || .library:
        _fail(node, 'not a value');
      default:
        return _core('Type');
    }
  }

  // Conditions that are kept in variables.

  /// Learns what the value of a variable tells that is the answer to a
  /// question from before.
  void _useCondition(_Answer known) {
    final now = _flow.now;
    final ifTrue = _flow.learned(now, known.at, known.ifTrue);
    final ifFalse = _flow.learned(now, known.at, known.ifFalse);
    if (identical(ifTrue, now) && identical(ifFalse, now)) return;
    _flow.setCondition(ifTrue, ifFalse);
    _flow.now = now;
  }

  /// What the last expression says if it is true or false.
  _Answer? get _answer => _flow.hasCondition
      ? (at: _flow.now, ifTrue: _flow.ifTrue, ifFalse: _flow.ifFalse)
      : null;

  /// Keeps an [answer] that is the value of [local].
  void _keepCondition(LocalId local, _Answer? answer) {
    if (answer != null) _conditions[_flow.version(local.index)] = answer;
  }

  // Names of classes.

  /// The class, the extension or the alias that an expression names, and the
  /// type arguments behind it.
  ({DeclarationId id, List<TypeId>? arguments})? _namedType(Node node) {
    switch (_tree.kind(node)) {
      case .name:
        if (_locals.meaning(node) != .none) return null;
        final meaning = _meaningOf(node, _tree.leftName(node), .get);
        return meaning.kind == .static ? _typeAt(meaning.declaration) : null;
      case .property:
        return _typeAt(_behindPrefix(node, .get));
      case .instantiate:
        final type = _namedType(_tree.leftNode(node));
        if (type == null) return null;
        return (
          id: type.id,
          arguments: _reader.readAll(_tree.rightPlace(node)),
        );
      default:
        return null;
    }
  }

  ({DeclarationId id, List<TypeId>? arguments})? _typeAt(DeclarationId id) {
    final kind = _declarations.kind(id);
    return kind.hasMembers || kind == .alias ? (id: id, arguments: null) : null;
  }

  /// The declaration that a name behind the prefix of an import means, or
  /// none.
  DeclarationId _behindPrefix(Node node, Slot slot) {
    final target = _tree.leftNode(node);
    if (_tree.kind(target) != .name || _locals.meaning(target) != .none) {
      return .none;
    }
    final prefix = _tree.leftName(target);
    if (_meaningOf(target, prefix, .get).kind != .prefix) return .none;
    final name = _tree.rightName(node);
    // It hides what the library has of this name.
    // [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L20279-L20285)
    final loads =
        _names.text(name) == 'loadLibrary' &&
        (_program.scopes.prefixIn(_file, prefix)?.defers(prefix) ?? false);
    if (loads) return .none;
    final found = _program.scopes.findIn(
      _file,
      prefix,
      name,
      slot: slot,
      at: (_file, node),
    );
    if (found == .none) {
      _fail(node, 'prefix has no such name');
    }
    return found;
  }

  /// The class whose static members an [id] stands for.
  DeclarationId _classOf(DeclarationId id) {
    if (_declarations.kind(id) != .alias) return id;
    final type = _program.headers.thisType(id);
    return _types.kind(type) == .interface ? _types.classOf(type) : .none;
  }

  /// Whether a member can be found behind the name of [id]. An alias of a type
  /// that is no class is only a value there.
  bool _hasStatics(DeclarationId id) => _classOf(id) != .none;

  /// The static member or the constructor [name] of a class or an extension.
  DeclarationId _staticIn(DeclarationId type, NameId name, Slot slot) {
    final owner = _classOf(type);
    final id = _declarations.find(
      owner,
      _declarations.keyOf(name, _library, slot),
    );
    if (id != .none && _declarations.isStatic(id) || slot == .set) return id;
    return .none;
  }

  /// The type that a constructor has as a function, whose type parameters are
  /// those of the class unless they have [arguments].
  TypeId _constructorType(
    Node node,
    DeclarationId type,
    NameId name,
    List<TypeId>? arguments,
  ) {
    final owner = ClassId(_classOf(type).index), headers = _program.headers;
    final id = _program.members.runConstructorOf(owner, name, _library);
    body.setMeaning(node, Meaning.of(.static, id.index));
    final constructor = _program.members.constructorType(owner, name, _library);
    if (constructor == TypeId.none) {
      _fail(node, "no constructor '${_names.text(name)}'");
    }
    final (first, count) = headers.variablesOf(type);
    if (arguments != null) {
      if (arguments.length != count) {
        _fail(node, 'expected $count type arguments');
      }
      if (!_program.bounds.isRegular(type, arguments)) {
        _fail(node, Inference._outOfBounds);
      }
    }
    if (type == owner) {
      return arguments == null
          ? _types.generalize(constructor, first, count)
          : _types.substitute(constructor, first, arguments);
    }
    final alias = arguments == null
        ? headers.thisType(type)
        : headers.typeOf(type, arguments);
    final inAlias = _types.substitute(
      constructor,
      headers.variablesOf(owner).$1,
      _types.arguments(alias),
    );
    return arguments == null
        ? _types.generalize(inAlias, first, count)
        : inAlias;
  }

  // Names that leave out the class.

  T _inShorthand<T>(Node node, TypeId context, T Function() infer) {
    final around = _shorthandContext;
    if (_startsShorthand(node)) _shorthandContext = _comparedWith ?? context;
    _comparedWith = null;
    final result = infer();
    _shorthandContext = around;
    return result;
  }

  /// The type of what is compared with a value of [type].
  TypeId _inferCompared(Node node, TypeId type, TypeId context) {
    if (_startsShorthand(node)) _comparedWith = type;
    return _infer(node, context);
  }

  bool _startsShorthand(Node node) => switch (_tree.kind(node)) {
    .shorthand => true,
    .property ||
    .nullProperty ||
    .element ||
    .nullElement ||
    .call ||
    .notNull ||
    .instantiate => _startsShorthand(_tree.leftNode(node)),
    .constant => _startsShorthand(_tree.leftNode(node)),
    _ => false,
  };

  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.10/dot-shorthands/feature-specification.md#L156-L198)
  DeclarationId _shorthandClass(Node node) {
    final type = _baseOf(_shorthandContext);
    if (_types.kind(type) == .nullType) return _program.headers.nullClass;
    if (_types.kind(type) != .interface) {
      _fail(node, 'no context type for this shorthand');
    }
    return _types.classOf(type);
  }

  TypeId _shorthand(Node node) =>
      _staticValue(node, _shorthandClass(node), null, _tree.leftName(node));

  /// The type of a static member or a constructor that is not called.
  TypeId _staticValue(
    Node node,
    DeclarationId type,
    List<TypeId>? arguments,
    NameId name,
  ) {
    final id = _staticIn(type, name, .get);
    if (id == .none) {
      final constructor = _constructorType(node, type, name, arguments);
      _requireInstances(node, type);
      return constructor;
    }
    body.setMeaning(node, Meaning.of(.static, id.index));
    return _valueOf(node, id);
  }
}
