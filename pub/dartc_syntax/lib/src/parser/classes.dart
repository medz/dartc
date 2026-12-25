part of '../parser.dart';

extension on Parser {
  Node _declaration() {
    final annotations = _annotations(), start = _place;
    final node = _startsClass
        ? _class()
        : switch (_kind) {
            .mixinWord when _ahead().isName => _mixin(.none),
            .enumWord => _enumeration(),
            .extensionWord when _ahead().isName || _ahead() == .less =>
              _extension(),
            .typedefWord when _ahead().isName || _isModifier => _alias(),
            _ => _methodOrFields(start, _memberModifiers()),
          };
    return _annotate(node, annotations);
  }

  /// Whether `class`, or `mixin` behind `base`, follows the words that are
  /// next.
  bool get _startsClass {
    var at = _at;
    while (_classModifier(_kindAt(at)) != .none) {
      at++;
    }
    return _kindAt(at) == .classWord ||
        at == _at + 2 && _kind == .baseWord && _kindAt(at).isName;
  }

  static Modifiers _classModifier(Token kind) => switch (kind) {
    .abstractWord => .abstract,
    .baseWord => .base,
    .interfaceWord => .interface,
    .finalWord => .isFinal,
    .sealedWord => .sealed,
    .mixinWord => .mixin,
    _ => .none,
  };

  Node _class() {
    var modifiers = Modifiers.none;
    while (_kind != .classWord) {
      if (_kind == .mixinWord && _ahead() != .classWord) {
        return _mixin(modifiers);
      }
      final next = _classModifier(_kind);
      final Modifiers before = switch (next) {
        .abstract || .sealed => .none,
        .mixin => Modifiers.abstract | .base,
        _ => .abstract,
      };
      if (!modifiers.isOnly(before)) _fail('This word can not be here.');
      if (next != .abstract) _since(3, 0, _place);
      modifiers |= next;
      _advance();
    }
    _advance();
    final header = _header(modifiers);
    if (_kind == .assign && !header.primary.isNone) {
      _fail('What applies mixins has no constructor of its own.');
    }
    if (_take(.assign)) {
      final parts = _classParts(
        header,
        modifiers: modifiers | .application,
        superclass: _type(),
        mixins: _kind == .withWord ? _types(.withWord) : _expectMixins(),
        interfaces: _types(.implementsWord),
      );
      return _end(_ofHeader(.classLike, header, parts));
    }
    final parts = _classParts(
      header,
      modifiers: modifiers,
      superclass: _take(.extendsWord) ? _type() : Node.none,
      mixins: _types(.withWord),
      interfaces: _types(.implementsWord),
      members: _members(header.name),
    );
    return _ofHeader(.classLike, header, parts);
  }

  Never _expectMixins() => _fail("'with' has to be here.");

  /// The name of a class with its type parameters and, if it has one in its
  /// header, its constructor.
  _Header _header(Modifiers modifiers, {bool isExtensionType = false}) {
    final isConst = _take(.constWord);
    final start = _place;
    // The core library declares a class with this name.
    final name = _kind == .functionWord ? _name() : _typeIdentifier();
    final types = _typeParameters();
    var primary = Node.none;
    if (isConst || _kind == .period || _kind == .openParen) {
      final place = _place;
      if (!isExtensionType) _since(3, 13, place);
      final constructor = _take(.period) ? _constructorName() : NameId.unnamed;
      final parameters = _parameters();
      if (isExtensionType && !_isPlain(parameters)) _since(3, 13, place);
      final parts = _tree.addAll([
        (isConst ? Modifiers.primary | .isConst : Modifiers.primary).bits,
        parameters.index,
        0,
        0,
        0,
      ]);
      primary = _tree.add(.constructor, place, constructor.index, parts.index);
    }
    return (start: start, name: name, types: types, primary: primary);
  }

  /// Whether there is one parameter in [list], with nothing special about it
  /// and no comma behind.
  bool _isPlain(Place list) {
    if (_tree.count(list) != 1 || _kindAt(_at - 2) == .comma) return false;
    final parts = ParameterParts(_tree.rightPlace(_tree.itemNode(list, 0)));
    return parts.modifiers(_tree) == .none;
  }

  Node _ofHeader(Kind kind, _Header header, Place parts) =>
      _tree.add(kind, header.start, header.name.index, parts.index);

  Place _classParts(
    _Header header, {
    Modifiers modifiers = .none,
    Node superclass = .none,
    Place mixins = .none,
    Place on = .none,
    Place interfaces = .none,
    Place constants = .none,
    Place members = .none,
  }) => _tree.addAll([
    modifiers.bits,
    header.types.index,
    superclass.index,
    mixins.index,
    on.index,
    interfaces.index,
    header.primary.index,
    constants.index,
    members.index,
  ]);

  Node _mixin(Modifiers modifiers) {
    _expect(.mixinWord);
    final start = _place, name = _typeIdentifier();
    final types = _typeParameters();
    final header = (start: start, name: name, types: types, primary: Node.none);
    final parts = _classParts(
      header,
      modifiers: modifiers,
      on: _types(.onWord),
      interfaces: _types(.implementsWord),
      members: _members(name),
    );
    return _ofHeader(.mixin, header, parts);
  }

  Node _extension() {
    final start = _expect(.extensionWord);
    if (_kind == .identifier && _nameAt(_at) == .type && _startsExtensionType) {
      _since(3, 3, start);
      _advance();
      final header = _header(.none, isExtensionType: true);
      final parts = _classParts(
        header,
        interfaces: _types(.implementsWord),
        members: _members(header.name),
      );
      return _ofHeader(.extensionType, header, parts);
    }
    if (_kind == .identifier && _nameAt(_at) == .type) {
      _fail('An extension can not have this name.');
    }
    final hasName = _kind != .less && (_kind != .onWord || _ahead() == .onWord);
    final place = hasName ? _place : start;
    final name = hasName ? _typeIdentifier() : NameId.none;
    final types = _typeParameters();
    final header = (start: place, name: name, types: types, primary: Node.none);
    if (_kind != .onWord) _fail("'on' has to be here.");
    final parts = _classParts(
      header,
      on: _types(.onWord),
      members: _members(name),
    );
    return _ofHeader(.extension, header, parts);
  }

  /// Whether the word behind this one names an extension type, and `type` is
  /// not the name of an extension.
  bool get _startsExtensionType =>
      _ahead() == .constWord ||
      _ahead().isName && (_ahead() != .onWord || _startsParameters(_at + 2));

  Node _enumeration() {
    _expect(.enumWord);
    final header = _header(.none);
    final place = _place;
    final mixins = _types(.withWord), interfaces = _types(.implementsWord);
    final hasMore = header.types != .none || _place != place;
    if (hasMore) _since(2, 17, header.start);
    final from = _items.length;
    var constants = Place.none, members = Place.none;
    if (_kind != .semicolon) {
      _expect(.openBrace);
      while (_kind != .semicolon && _kind != .closeBrace) {
        _push(_enumConstant());
        if (!_take(.comma)) break;
      }
      constants = _list(from);
      if (_kind == .semicolon) _since(2, 17, _place);
      if (_take(.semicolon)) {
        while (_kind != .closeBrace) {
          _push(_member(header.name));
        }
        members = _list(from);
      }
    }
    if (constants == .none) _fail('An enum has a value.');
    _expect(.closeBrace);
    final parts = _classParts(
      header,
      mixins: mixins,
      interfaces: interfaces,
      constants: constants,
      members: members,
    );
    return _ofHeader(.enumeration, header, parts);
  }

  Node _enumConstant() {
    final annotations = _annotations(), start = _place, name = _name();
    final types = _typeArguments();
    final constructor = _take(.period) ? _constructorName() : NameId.none;
    if (_kind == .less || _kind == .period || _kind == .openParen) {
      _since(2, 17, _place);
    }
    final needsArguments = types != .none || constructor != .none;
    final arguments = _kind == .openParen || needsArguments
        ? _arguments(types)
        : Arguments(_tree.addRecord(types.index, 0));
    final parts = _tree.addRecord(constructor.index, arguments.place.index);
    final node = _tree.add(.enumConstant, start, name.index, parts.index);
    return _annotate(node, annotations);
  }

  Node _alias() {
    _expect(.typedefWord);
    final isOld = !(_ahead() == .assign || _isGenericAlias);
    final result = isOld && _startsTypedName ? _type() : Node.none;
    final start = _place, name = _typeIdentifier();
    final types = _typeParameters();
    final Node type;
    if (isOld) {
      final parts = _tree.addRecord(0, _parameters().index);
      type = _tree.add(.functionType, start, result.index, parts.index);
    } else {
      _expect(.assign);
      type = _type();
    }
    final parts = _tree.addRecord(types.index, type.index);
    return _end(_tree.add(.alias, start, name.index, parts.index));
  }

  bool get _isGenericAlias {
    if (_ahead() != .less) return false;
    final end = _skipTypeParameters(_at + 1);
    return end >= 0 && _kindAt(end) == .assign;
  }
}

typedef _Header = ({int start, NameId name, Place types, Node primary});
