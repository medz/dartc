part of '../parser.dart';

extension on Parser {
  /// A pattern with a condition behind it, if any.
  Node _guarded() {
    final pattern = _pattern(), start = _place;
    return _take(.whenWord)
        ? _add(.guarded, start, pattern, _expression())
        : pattern;
  }

  Node _pattern() {
    var node = _patternAnd();
    while (_kind == .either) {
      final start = _expect(.either);
      node = _add(.orPattern, start, node, _patternAnd());
    }
    return node;
  }

  Node _patternAnd() {
    var node = _relationalPattern();
    while (_kind == .both) {
      final start = _expect(.both);
      node = _add(.andPattern, start, node, _relationalPattern());
    }
    return node;
  }

  Node _relationalPattern() {
    final level = _level;
    if (!level.isSingle || _kind == .less && _startsTypedCollection) {
      return _unaryPattern();
    }
    final start = _place;
    final kind = switch (_operator()) {
      .equal => Kind.equalPattern,
      .notEqual => Kind.notEqualPattern,
      .less => Kind.lessPattern,
      .lessEqual => Kind.lessEqualPattern,
      .greater => Kind.greaterPattern,
      .greaterEqual => Kind.greaterEqualPattern,
      _ => _fail('A pattern has to be here.', start),
    };
    return _add(kind, start, _binary(_Level.or.index));
  }

  bool get _startsTypedCollection =>
      _closingLiteral(_skipTypeArguments(_at)) >= 0;

  Node _unaryPattern() {
    final node = _primaryPattern(), start = _place;
    if (_take(.question)) return _add(.nullCheckPattern, start, node);
    if (_take(.not)) return _add(.nullAssertPattern, start, node);
    if (_take(.asWord)) return _add(.castPattern, start, node, _type());
    return node;
  }

  Node _primaryPattern() {
    switch (_kind) {
      case .finalWord || .varWord:
        return _variablePattern();
      case .openParen:
        return _startsVariablePattern ? _variablePattern() : _recordPattern();
      case .less || .openBracket || .openBrace:
        return _collectionPattern();
      case .minus:
        final start = _expect(.minus);
        final number = switch (_kind) {
          .integer || .hexadecimal => _literal(.integer),
          .floating => _literal(.floating),
          _ => _fail('A number has to be here.'),
        };
        final value = _add(.negate, start, number);
        return _add(.constantPattern, start, value);
      case .period:
        return _constantPattern(_shorthand());
      default:
        if (_kind == .voidWord || _kind.isName) return _namedPattern();
        return _constantPattern(_constantValue());
    }
  }

  Node _constantPattern(Node value) =>
      _add(.constantPattern, _tree.start(value), value);

  Node _constantValue() => switch (_kind) {
    .integer ||
    .hexadecimal ||
    .floating ||
    .string ||
    .stringHead ||
    .nullWord ||
    .trueWord ||
    .falseWord ||
    .hash => _primary(),
    .constWord => _constant(isPattern: true),
    _ => _fail('A pattern has to be here.'),
  };

  /// Whether a type with the name of a variable is next, which cannot be `when`
  /// or `as`.
  bool get _startsVariablePattern {
    final end = _skipType(_at);
    if (end < 0) return false;
    final name = _kindAt(end);
    return name.isName && name != .whenWord && name != .asWord;
  }

  /// The pattern of a declaration, whose word in front is for all variables.
  Node _declaredPattern() {
    final around = _isDeclaring;
    _isDeclaring = true;
    final pattern = _pattern();
    _isDeclaring = around;
    return pattern;
  }

  Node _variablePattern() {
    final modifiers = _variableModifiers();
    if (_isDeclaring && modifiers != .none) {
      _fail('The word in front of the pattern is for all variables.');
    }
    final type = _startsVariablePattern ? _type() : Node.none;
    final start = _place;
    if (_kind == .whenWord || _kind == .asWord) {
      _fail('A variable in a pattern cannot have this name.');
    }
    final name = _patternName();
    final parts = _tree.addRecord(modifiers.bits, type.index);
    return _tree.add(.variablePattern, start, name.index, parts.index);
  }

  /// A name in a pattern, where `_` is a wildcard in every version.
  NameId _patternName() {
    final name = _name();
    return name == .underscore ? .wildcard : name;
  }

  Node _namedPattern() {
    if (_startsVariablePattern) return _variablePattern();
    final start = _place, end = _skipType(_at);
    if (_startsObjectPattern) {
      final type = _typeName();
      return _tree.add(.objectPattern, start, type.index, _fields().index);
    }
    if (_ahead() != .period) {
      return _tree.add(.namePattern, start, _patternName().index);
    }
    var value = _tree.add(.name, start, _name().index);
    for (var i = 0; i < 2 && _take(.period); i++) {
      value = _named(.property, value);
    }
    if (_kind == .less && end >= 0) _fail('A pattern has no type arguments.');
    return _add(.constantPattern, start, value);
  }

  bool get _startsObjectPattern {
    if (!_namesType(_kind)) return false;
    return _closingObject(_skipTypeName(_at)) >= 0;
  }

  Node _recordPattern() {
    final start = _place, fields = _fields();
    // One pattern without a name or a comma is only in parentheses.
    if (_tree.count(fields) == 1 && _kindAt(_at - 2) != .comma) {
      final field = _tree.itemNode(fields, 0);
      if (_tree.kind(field) != .fieldPattern) return field;
    }
    return _tree.add(.recordPattern, start, fields.index);
  }

  /// The patterns in parentheses, some of them with names.
  Place _fields() {
    _expect(.openParen);
    final from = _items.length;
    while (_kind != .closeParen) {
      _push(_fieldPattern());
      if (!_take(.comma)) break;
    }
    _expect(.closeParen);
    return _list(from);
  }

  Node _fieldPattern() {
    final start = _place;
    if (_take(.colon)) {
      final pattern = _pattern(), name = _nameOf(pattern);
      if (name == .none || name == .wildcard) {
        _fail('A field without a name needs a variable that has one.', start);
      }
      return _tree.add(.fieldPattern, start, name.index, pattern.index);
    }
    if (!_kind.isName || _ahead() != .colon) return _pattern();
    final name = _name();
    _advance();
    return _tree.add(.fieldPattern, start, name.index, _pattern().index);
  }

  /// The name of the variable that a [pattern] sets.
  NameId _nameOf(Node pattern) => switch (_tree.kind(pattern)) {
    .variablePattern || .namePattern => _tree.leftName(pattern),
    .nullCheckPattern ||
    .nullAssertPattern ||
    .castPattern => _nameOf(_tree.leftNode(pattern)),
    _ => .none,
  };

  Node _collectionPattern() {
    final start = _place, types = _typeArguments(), from = _items.length;
    if (_take(.openBracket)) {
      while (_kind != .closeBracket) {
        _push(_kind == .spread ? _restPattern() : _pattern());
        if (!_take(.comma)) break;
      }
      _expect(.closeBracket);
      return _tree.add(.listPattern, start, types.index, _list(from).index);
    }
    _expect(.openBrace);
    while (_kind != .closeBrace) {
      final place = _place, key = _within(_expression);
      _expect(.colon);
      _push(_add(.entryPattern, place, key, _pattern()));
      if (!_take(.comma)) break;
    }
    if (_items.length == from) _fail('A map in a pattern has an entry.');
    _expect(.closeBrace);
    return _tree.add(.mapPattern, start, types.index, _list(from).index);
  }

  Node _restPattern() {
    final start = _expect(.spread);
    final isAlone = _kind == .comma || _kind == .closeBracket;
    return _add(.restPattern, start, isAlone ? Node.none : _pattern());
  }
}
