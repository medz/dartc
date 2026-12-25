part of '../parser.dart';

extension on Parser {
  Node _expression({bool cascades = true}) {
    if (_kind == .throwWord) {
      final start = _expect(.throwWord);
      return _add(.throwing, start, _expression(cascades: cascades));
    }
    if (_startsPatternAssignment) {
      _since(3, 0, _place);
      final pattern = _pattern(), start = _expect(.assign);
      final value = _expression(cascades: cascades);
      return _add(.assignPattern, start, pattern, value);
    }
    final target = _conditional(), start = _place, kind = _assignment();
    if (kind != .none) {
      _checkAssignable(target, start);
      return _add(kind, start, target, _expression(cascades: cascades));
    }
    final isCascade = _kind == .cascade || _kind == .nullCascade;
    return cascades && isCascade ? _cascade(target) : target;
  }

  void _checkAssignable(Node node, int place) {
    if (!_tree.kind(node).isAssignable) {
      _fail('Nothing can be assigned to this.', place);
    }
  }

  Node _conditional() {
    final condition = _binary(_Level.ifNull.index);
    if (_kind != .question) return condition;
    final start = _expect(.question);
    _colons++;
    final then = _expression(cascades: false);
    _colons--;
    _expect(.colon);
    final otherwise = _expression(cascades: false);
    final parts = _tree.addRecord(then.index, otherwise.index);
    return _tree.add(.conditional, start, condition.index, parts.index);
  }

  /// An expression with the operators that bind at least as tightly as
  /// the [_Level] with the index [lowest].
  Node _binary(int lowest) {
    var node = _unary();
    var limit = _Level.values.length, wasTyped = false;
    while (true) {
      final level = _level;
      if (level == .none || level.index < lowest) return node;
      // The grammar has neither `a < b as T` nor `a as T < b` without
      // parentheses, but published packages have them, and each means only
      // one thing.
      final isTyped = _kind == .asWord || _kind == .isWord;
      final canFollow = isTyped != wasTyped && level.index == limit;
      if (level.index >= limit && !canFollow) {
        _fail('This operator needs parentheses around what is in front of it.');
      }
      final start = _place, kind = _operator();
      if (kind == .isType) {
        final test = _take(.not) ? Kind.isNotType : Kind.isType;
        node = _add(test, start, node, _typeNotVoid(isTest: true));
      } else if (kind == .asType) {
        node = _add(kind, start, node, _typeNotVoid(isTest: true));
      } else {
        node = _add(kind, start, node, _binary(level.index + 1));
      }
      limit = level.isSingle ? level.index : level.index + 1;
      wasTyped = isTyped;
    }
  }

  Node _unary() {
    final start = _place;
    switch (_kind) {
      case .minus:
        return _prefixed(.negate, start);
      case .not:
        return _prefixed(.not, start);
      case .tilde:
        return _prefixed(.complement, start);
      case .awaitWord when _isAsync:
        return _prefixed(.awaiting, start);
      case .increment || .decrement:
        final kind = _kind == .increment ? Kind.increment : Kind.decrement;
        final node = _prefixed(kind, start);
        _checkAssignable(_tree.leftNode(node), start);
        return node;
      default:
        return _postfix();
    }
  }

  Node _prefixed(Kind kind, int start) {
    _advance();
    return _add(kind, start, _unary());
  }

  Node _postfix() {
    final node = _selectors(_primary());
    if (_kind != .increment && _kind != .decrement) return node;
    final start = _place;
    _checkAssignable(node, start);
    final kind = _kind == .increment
        ? Kind.incrementAfter
        : Kind.decrementAfter;
    _advance();
    return _add(kind, start, node);
  }

  /// What follows [target] and is applied to it.
  Node _selectors(Node target) {
    var node = target;
    while (true) {
      final start = _place;
      switch (_kind) {
        case .period || .nullPeriod:
          final kind = _kind == .period ? Kind.property : Kind.nullProperty;
          _advance();
          node = _named(kind, node);
        case .openBracket:
          node = _index(.element, node);
        case .question when _ahead() == .openBracket && !_isConditional:
          _advance();
          node = _index(.nullElement, node);
        case .not:
          _advance();
          node = _add(.notNull, start, node);
        case .openParen:
          node = _call(node, .none);
        case .less when _startsTypeArguments:
          final types = _typeArguments();
          if (_kind != .openParen && _kind != .period) _since(2, 15, start);
          node = _kind == .openParen
              ? _call(node, types)
              : _tree.add(.instantiate, start, node.index, types.index);
        default:
          return node;
      }
    }
  }

  Node _named(Kind kind, Node target) {
    final start = _place, name = _constructorName();
    return _tree.add(kind, start, target.index, name.index);
  }

  Node _index(Kind kind, Node target) {
    final start = _expect(.openBracket), index = _within(_expression);
    _expect(.closeBracket);
    return _add(kind, start, target, index);
  }

  Node _call(Node target, Place types) {
    final start = _place, arguments = _arguments(types);
    return _tree.add(.call, start, target.index, arguments.place.index);
  }

  Node _cascade(Node target) {
    final start = _place;
    final kind = _kind == .cascade ? Kind.cascade : Kind.nullCascade;
    final from = _items.length;
    while (_kind == .cascade || _kind == .nullCascade) {
      if (_kind == .nullCascade && _items.length > from) {
        _fail('Only the first section of a cascade can ask for null.');
      }
      final place = _place;
      _advance();
      _push(_section(_add(.cascadeTarget, place)));
    }
    return _tree.add(kind, start, target.index, _list(from).index);
  }

  Node _section(Node target) {
    final first = _kind == .openBracket
        ? _index(.element, target)
        : _named(.property, target);
    final node = _selectors(first), start = _place, kind = _assignment();
    if (kind == .none) return node;
    _checkAssignable(node, start);
    return _add(kind, start, node, _expression(cascades: false));
  }
}
