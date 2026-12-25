part of '../parser.dart';

/// What a body belongs to.
enum _Owner() {
  closure,
  statement,
  member,
}

extension on Parser {
  /// An expression without operators and selectors around.
  Node _primary() {
    final start = _place;
    switch (_kind) {
      case .integer || .hexadecimal:
        return _literal(.integer);
      case .floating:
        return _literal(.floating);
      case .nullWord:
        return _literal(.nullLiteral);
      case .trueWord:
        return _literal(.trueLiteral);
      case .falseWord:
        return _literal(.falseLiteral);
      case .thisWord:
        return _literal(.thisExpression);
      case .superWord:
        return _super();
      case .string || .stringHead:
        return _string();
      case .hash:
        return _symbol();
      case .openParen:
        return _allowsFunctions && _startsFunction(_at)
            ? _closure()
            : _parentheses();
      case .less when _allowsFunctions && _startsFunction(_at):
        return _closure();
      case .less || .openBracket || .openBrace:
        return _collection();
      case .constWord:
        return _constant();
      case .newWord:
        _advance();
        return _create(start);
      case .switchWord:
        return _switchExpression();
      case .period:
        return _shorthand();
      default:
        if (!_kind.isName) _fail('An expression has to be here.');
        return _tree.add(.name, start, _name().index);
    }
  }

  /// `super` is only the target of a member.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L8490-L8505)
  Node _super() {
    final isBehindOperator =
        _at > 0 &&
        (_tokens.kind(_at - 1) == .minus || _tokens.kind(_at - 1) == .tilde);
    final node = _literal(.superExpression);
    final hasMember = switch (_kind) {
      .period || .openBracket || .openParen => true,
      .isWord || .asWord || .ifNull || .both || .either => false,
      _ => _level != .none || isBehindOperator,
    };
    if (!hasMember) _fail("'super' is no value.", _tree.start(node));
    return node;
  }

  Node _literal(Kind kind) {
    final start = _place;
    _advance();
    return _add(kind, start);
  }

  Node _shorthand() {
    final start = _expect(.period);
    _since(3, 10, start);
    return _tree.add(.shorthand, start, _constructorName().index);
  }

  /// `new` or `const` was in front of this, at [start].
  Node _create(int start) {
    final constructor = _constructor(), arguments = _arguments(.none);
    final place = arguments.place.index;
    return _tree.add(.create, start, constructor.index, place);
  }

  /// A pattern can have any constant in parentheses.
  Node _constant({bool isPattern = false}) {
    final start = _expect(.constWord);
    final value = switch (_kind) {
      .openBracket || .openBrace || .less => _collection(),
      .openParen => _parentheses(),
      .period => _call(_shorthand(), .none),
      _ => _create(start),
    };
    if (!isPattern && _tree.kind(value) == .parenthesized) {
      _fail('Only a record can be constant so.', start);
    }
    return _add(.constant, start, value);
  }

  Node _string() {
    final start = _place, first = _stringPart();
    if (_kind != .string && _kind != .stringHead) return first;
    final from = _items.length;
    _push(first);
    while (_kind == .string || _kind == .stringHead) {
      _push(_stringPart());
    }
    return _tree.add(.adjacentStrings, start, _list(from).index);
  }

  Node _stringPart() {
    final start = _place;
    if (_take(.string)) return _add(.string, start);
    final from = _items.length;
    _items.add(_expect(.stringHead));
    while (true) {
      if (_tree.source[_place - 1] != 0x24) {
        _push(_within(_expression));
      } else if (_kind == .thisWord) {
        _push(_literal(.thisExpression));
      } else {
        // The name ends where the text behind it starts.
        final name = _nameFrom(_place, _tokens.start(_at + 1));
        _push(_tree.add(.name, _place, name.index));
        _advance();
      }
      _items.add(_place);
      if (_take(.stringTail)) break;
      _expect(.stringMiddle);
    }
    return _tree.add(.interpolation, start, _list(from).index);
  }

  Node _symbol() {
    final start = _expect(.hash);
    if (_take(.voidWord)) {
      return _tree.add(.symbol, start, _names.add('void').index);
    }
    final name = _kind.isName ? _periodName() : _operatorName();
    return _tree.add(.symbol, start, name.index);
  }

  /// Names with periods between them, as one name.
  NameId _periodName() {
    final first = _name();
    if (_kind != .period) return first;
    final text = StringBuffer(_names.text(first));
    while (_take(.period)) {
      text.write('.${_names.text(_name())}');
    }
    return _names.add('$text');
  }

  Node _closure() {
    final start = _place, types = _typeParameters();
    final parameters = _parameters();
    return _function(start, .none, .none, .none, types, parameters, .closure);
  }

  /// The function that the body belongs to that is next.
  Node _function(
    int start,
    NameId name,
    Modifiers modifiers,
    Node result,
    Place types,
    Place parameters,
    _Owner owner,
  ) {
    final (:body, modifiers: kind) = _body(owner);
    final parts = _tree.addAll([
      (modifiers | kind).bits,
      result.index,
      types.index,
      parameters.index,
      body.index,
    ]);
    return _tree.add(.function, start, name.index, parts.index);
  }

  Node _switchExpression() {
    final start = _expect(.switchWord), value = _condition();
    _since(3, 0, start);
    _expect(.openBrace);
    final colons = _colons, allowsFunctions = _allowsFunctions;
    _colons = 0;
    final from = _items.length;
    while (_kind != .closeBrace) {
      _allowsFunctions = false;
      final pattern = _guarded();
      _allowsFunctions = true;
      final place = _expect(.arrow);
      _push(_add(.switchCase, place, pattern, _expression()));
      if (!_take(.comma)) break;
    }
    _expect(.closeBrace);
    _colons = colons;
    _allowsFunctions = allowsFunctions;
    final cases = _list(from);
    return _tree.add(.switchExpression, start, value.index, cases.index);
  }

  /// An expression in the parentheses of a statement.
  Node _condition() {
    _expect(.openParen);
    final node = _within(_expression);
    _expect(.closeParen);
    return node;
  }
}
