part of '../parser.dart';

extension on Parser {
  /// The members in braces of what is called [owner].
  Place _members(NameId owner) {
    if (_kind == .semicolon) _since(3, 13, _place);
    if (_take(.semicolon)) return .none;
    _expect(.openBrace);
    final from = _items.length;
    while (_kind != .closeBrace) {
      _push(_member(owner));
    }
    _advance();
    return _list(from);
  }

  Node _member(NameId owner) {
    final annotations = _annotations(), start = _place;
    if (_kind == .thisWord) return _annotate(_primaryBody(), annotations);
    var modifiers = _memberModifiers();
    if (_kind == .factoryWord && !modifiers.has(.static) && _startsFactory) {
      _advance();
      modifiers |= .factory;
    }
    final node = _startsConstructor(owner, modifiers)
        ? _constructorOf(owner, modifiers)
        : _methodOrFields(start, modifiers);
    return _annotate(node, annotations);
  }

  Modifiers _memberModifiers() {
    var modifiers = Modifiers.none;
    while (true) {
      final next = switch (_kind) {
        .externalWord => Modifiers.external,
        .staticWord => Modifiers.static,
        .abstractWord => Modifiers.abstract,
        .covariantWord => Modifiers.covariant,
        .lateWord => Modifiers.late,
        .finalWord => Modifiers.isFinal,
        .varWord => Modifiers.isVar,
        .constWord => Modifiers.isConst,
        _ => Modifiers.none,
      };
      if (next == .none || _kind.isName && !_isModifier) return modifiers;
      if (!modifiers.isOnly(_before(next))) {
        _fail('modifiers are in the wrong order');
      }
      modifiers |= next;
      _advance();
    }
  }

  /// The words that can be in front of the one that [next] is.
  static Modifiers _before(Modifiers next) => switch (next) {
    .static => .external,
    .covariant => Modifiers.external | .abstract,
    .late => Modifiers.static | .covariant,
    .isFinal ||
    .isVar => Modifiers.external | .static | .abstract | .covariant | .late,
    .isConst => Modifiers.external | .static,
    _ => .none,
  };

  /// Whether the `factory` that is next starts a constructor.
  bool get _startsFactory =>
      _ahead() == .openParen && _version.hasPrimaryConstructors ||
      _ahead().isName &&
          (_ahead(2) == .openParen ||
              _ahead(2) == .period && _ahead(4) == .openParen);

  bool _startsConstructor(NameId owner, Modifiers modifiers) {
    if (modifiers.has(.factory) || _kind == .newWord) return true;
    if (!_kind.isName || modifiers.has(.static) || _nameAt(_at) != owner) {
      return false;
    }
    return _ahead() == .openParen ||
        _ahead() == .period && _ahead(3) == .openParen;
  }

  /// A method, a getter, a setter, an operator, a function of a library or the
  /// variables of either.
  Node _methodOrFields(int start, Modifiers modifiers) {
    final type = _startsDeclaredType ? _type(declared: true) : Node.none;
    final accessor = switch (_kind) {
      .getWord when _ahead().isName => Modifiers.getter,
      .setWord when _ahead().isName => Modifiers.setter,
      .operatorWord when _startsOperator => Modifiers.operator,
      _ => Modifiers.none,
    };
    if (accessor == .none && !_startsParameters(_at + 1)) {
      if (type.isNone && !modifiers.has(_declaring)) {
        _fail("expected a type or 'var'", start);
      }
      return _end(_variables(start, modifiers, type));
    }
    if (modifiers.has(
      _ofVariables | (accessor == .operator ? .static : .none),
    )) {
      _fail('modifier is not allowed here', start);
    }
    if (accessor != .none) _advance();
    final place = _place;
    var name = accessor == .operator ? _operatorName() : _name();
    final types = _typeParameters();
    final parameters = accessor == .getter ? Place.none : _parameters();
    if (accessor == .operator &&
        _tree.source[place] == 0x2d &&
        parameters == .none) {
      name = .negate;
    }
    return _function(
      place,
      name,
      modifiers | accessor,
      type,
      types,
      parameters,
      .member,
    );
  }

  /// The words that tell without a type that a variable follows.
  static final _declaring = Modifiers.isFinal | .isVar | .isConst;

  /// The words that can not be in front of a function.
  static final _ofVariables = _declaring | .late | .abstract | .covariant;

  bool get _startsOperator {
    if (_ahead() == .openParen) return false;
    if (_ahead() == .less) return _ahead(2) == .openParen;
    return !_ahead().isName &&
        _ahead() != .semicolon &&
        _ahead() != .comma &&
        _ahead() != .assign;
  }

  /// `C(…)`, `C.name(…)`, `new(…)` or, with `factory` in front, `name(…)`.
  Node _constructorOf(NameId owner, Modifiers modifiers) {
    final start = _place;
    final allowed = Modifiers.external | .isConst | .factory;
    if (!modifiers.isOnly(allowed)) _fail('modifier is not allowed here');
    var name = NameId.unnamed;
    if (_kind == .newWord) _since(3, 13, start);
    if (_take(.newWord)) {
      if (_kind != .openParen) name = _name();
    } else if (_kind != .openParen) {
      final first = _name();
      if (_take(.period)) {
        if (first != owner) _fail('a constructor needs the name of its class');
        name = _constructorName();
      } else if (first != owner) {
        if (!modifiers.has(.factory)) _fail('expected a type', start);
        _since(3, 13, start);
        name = first;
      }
    }
    final parameters = _parameters();
    var initializers = Place.none, target = Node.none;
    ({Node body, Modifiers modifiers}) end;
    if (modifiers.has(.factory) && _take(.assign)) {
      target = _constructor();
      end = (body: _add(.noBody, _place), modifiers: .none);
      _expect(.semicolon);
    } else {
      if (!modifiers.has(.factory)) initializers = _initializers();
      end = _body(.member);
    }
    final parts = _tree.addAll([
      (modifiers | end.modifiers).bits,
      parameters.index,
      initializers.index,
      end.body.index,
      target.index,
    ]);
    return _tree.add(.constructor, start, name.index, parts.index);
  }

  /// `this : …;`, which belongs to the constructor in the header.
  Node _primaryBody() {
    _since(3, 13, _place);
    final start = _expect(.thisWord), initializers = _initializers();
    // It is always read, as few classes have one.
    final skipsBodies = _skipsBodies;
    _skipsBodies = false;
    final place = _place;
    final (:body, :modifiers) = _body(.member);
    _skipsBodies = skipsBodies;
    if (modifiers != .none) {
      _fail('a constructor cannot be async or a generator', place);
    }
    if (_tree.kind(body) == .expressionBody) {
      _fail("a constructor cannot have a body with '=>'", place);
    }
    return _tree.add(.primaryBody, start, initializers.index, body.index);
  }

  Place _initializers() {
    if (!_take(.colon)) return .none;
    final from = _items.length, allowsFunctions = _allowsFunctions;
    _allowsFunctions = false;
    do {
      _push(_initializer());
    } while (_take(.comma));
    _allowsFunctions = allowsFunctions;
    return _list(from);
  }

  Node _initializer() {
    final start = _place;
    switch (_kind) {
      case .assertWord:
        return _assertion();
      case .superWord:
        _advance();
        return _constructorCall(.superInitializer, start);
      case .thisWord:
        _advance();
        final isField = _kind == .period && _ahead(2) == .assign;
        if (!isField) return _constructorCall(.thisInitializer, start);
        _advance();
      default:
        break;
    }
    final place = _place, name = _name();
    _expect(.assign);
    final value = _expression();
    return _tree.add(.fieldInitializer, place, name.index, value.index);
  }

  Node _constructorCall(Kind kind, int start) {
    final name = _take(.period) ? _constructorName() : NameId.unnamed;
    final arguments = _arguments(.none);
    return _tree.add(kind, start, name.index, arguments.place.index);
  }
}
