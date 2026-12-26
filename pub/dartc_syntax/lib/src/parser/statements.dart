part of '../parser.dart';

extension on Parser {
  Node _statement() {
    final start = _place;
    switch (_kind) {
      case .openBrace when !_startsPatternAssignment:
        return _block();
      case .semicolon:
        return _literal(.empty);
      case .ifWord:
        return _branch(isElement: false);
      case .forWord:
        return _loop(isElement: false);
      case .awaitWord when _isAsync && _ahead() == .forWord:
        return _loop(isElement: false);
      case .whileWord:
        _advance();
        final condition = _condition();
        return _add(.whileLoop, start, condition, _statement());
      case .doWord:
        return _doLoop();
      case .switchWord:
        return _switchStatement();
      case .tryWord:
        return _tryStatement();
      case .returnWord:
        _advance();
        final value = _kind == .semicolon ? Node.none : _expression();
        return _end(_add(.returning, start, value));
      case .breakWord || .continueWord:
        return _jump();
      case .rethrowWord:
        return _end(_literal(.rethrowing));
      case .assertWord:
        return _end(_assertion());
      case .yieldWord when _isGenerator:
        _advance();
        final kind = _take(.star) ? Kind.yieldingAll : Kind.yielding;
        return _end(_add(kind, start, _expression()));
      default:
        return _otherStatement();
    }
  }

  Node _otherStatement() {
    if (_kind.isName && _ahead() == .colon) {
      final start = _place, name = _name();
      _advance();
      return _tree.add(.labeled, start, name.index, _statement().index);
    }
    if (_startsDeclaration) return _localDeclaration();
    final start = _place;
    return _end(_add(.expressionStatement, start, _expression()));
  }

  Node _end(Node statement) {
    _expect(.semicolon);
    return statement;
  }

  Node _jump() {
    final start = _place;
    final kind = _kind == .breakWord ? Kind.breaking : Kind.continuing;
    _advance();
    final label = _kind == .semicolon ? NameId.none : _name();
    return _end(_tree.add(kind, start, label.index));
  }

  Node _assertion() {
    final start = _expect(.assertWord);
    _expect(.openParen);
    final condition = _within(_expression);
    final hasMessage = _take(.comma) && _kind != .closeParen;
    final message = hasMessage ? _within(_expression) : Node.none;
    if (hasMessage) _take(.comma);
    _expect(.closeParen);
    return _add(.asserting, start, condition, message);
  }

  /// Whether a variable or a function is declared next.
  bool get _startsDeclaration {
    switch (_kind) {
      case .finalWord || .varWord || .at || .voidWord:
        return true;
      case .constWord:
        final end = _skipType(_at + 1);
        return end >= 0 && _kindAt(end).isName ||
            _ahead().isName && _ahead(2) == .assign;
      case .lateWord when _isModifier:
        return true;
      case .awaitWord when _isAsync:
        return false;
      default:
        break;
    }
    final end = _skipType(_at);
    if (end >= 0 && _kindAt(end).isName) {
      final isDeclared = switch (_kindAt(end + 1)) {
        .assign => !_assignsInCondition(end),
        .semicolon || .comma || .inWord => true,
        .openParen || .less => _startsFunction(end + 1),
        _ => false,
      };
      if (isDeclared) return true;
    }
    final name = _skipResultType(_at);
    return name > _at && _namesFunction(name) ||
        _kind.isName && _startsParameters(_at + 1) && _startsFunction(_at + 1);
  }

  /// Whether the name at [name], with a question mark in front of it, is a
  /// target in a conditional expression instead of a nullable variable.
  bool _assignsInCondition(int name) {
    if (_kindAt(name - 1) != .question) return false;
    final at = _at;
    _goTo(name - 1);
    final isConditional = _isConditional;
    _goTo(at);
    return isConditional;
  }

  /// `late`, `final`, `const` and `var`.
  Modifiers _variableModifiers() {
    var modifiers = Modifiers.none;
    if (_kind == .lateWord && _isModifier) {
      _advance();
      modifiers = .late;
    }
    if (_take(.finalWord)) return modifiers | .isFinal;
    if (_take(.varWord)) return modifiers | .isVar;
    if (modifiers == .none && _take(.constWord)) return .isConst;
    return modifiers;
  }

  Node _localDeclaration() {
    final annotations = _annotations(), start = _place;
    final modifiers = _variableModifiers();
    if (_startsPatternOf(modifiers)) {
      final pattern = _declaredPattern(), kind = _patternKind(modifiers);
      _expect(.assign);
      return _end(_add(kind, start, pattern, _expression()));
    }
    final type = _startsDeclaredType ? _type(declared: true) : Node.none;
    if (_startsParameters(_at + 1) && modifiers == .none) {
      final place = _place, name = _name();
      final types = _typeParameters(), parameters = _parameters();
      final function = _function(
        place,
        name,
        modifiers,
        type,
        types,
        parameters,
        .statement,
      );
      return _annotate(function, annotations);
    }
    _requireDeclaring(modifiers, type, start);
    return _annotate(_end(_variables(start, modifiers, type)), annotations);
  }

  /// Requires a type or a word that tells that variables are declared.
  void _requireDeclaring(Modifiers modifiers, Node type, int start) {
    if (type.isNone && modifiers.isOnly(.late)) {
      _fail("expected a type or 'var'", start);
    }
  }

  /// Whether a pattern follows the [modifiers].
  bool _startsPatternOf(Modifiers modifiers) {
    if (modifiers != .isFinal && modifiers != .isVar) return false;
    if (_startsTypedName) return false;
    final isPattern =
        !_kind.isName ||
        switch (_ahead()) {
          .openParen || .period || .less => true,
          _ => false,
        };
    if (isPattern) _since(3, 0, _place);
    return isPattern;
  }

  Kind _patternKind(Modifiers modifiers) =>
      modifiers == .isFinal ? .declareFinal : .declareVar;

  Node _variables(int start, Modifiers modifiers, Node type) {
    if (modifiers.has(.isVar) && !type.isNone) {
      _fail("expected a type or 'var'", start);
    }
    final from = _items.length;
    do {
      final place = _place, name = _name();
      final value = _take(.assign) ? _expression() : Node.none;
      if (value.isNone && modifiers.has(.isConst)) {
        _fail('a constant needs a value', place);
      }
      if (!value.isNone && modifiers.has(Modifiers.abstract | .external)) {
        _fail('an abstract or external variable cannot have a value', place);
      }
      if (modifiers.has(.covariant) &&
          modifiers.has(.isFinal) &&
          !(modifiers.has(.late) && value.isNone)) {
        _fail("'covariant' needs a field that can be set", place);
      }
      _push(_tree.add(.variable, place, name.index, value.index));
    } while (_take(.comma));
    final parts = _tree.addRecord(modifiers.bits, type.index);
    return _tree.add(.variables, start, parts.index, _list(from).index);
  }

  Node _branch({required bool isElement}) {
    final start = _expect(.ifWord), condition = _caseCondition();
    final then = isElement ? _element() : _statement();
    final otherwise = !_take(.elseWord)
        ? Node.none
        : isElement
        ? _element()
        : _statement();
    final parts = _tree.addRecord(then.index, otherwise.index);
    return _tree.add(.branch, start, condition.index, parts.index);
  }

  /// A condition that can match a pattern.
  Node _caseCondition() {
    _expect(.openParen);
    final value = _within(_expression), start = _place;
    if (_kind == .caseWord) _since(3, 0, start);
    final node = _take(.caseWord)
        ? _add(.caseCondition, start, value, _within(_guarded))
        : value;
    _expect(.closeParen);
    return node;
  }

  Node _tryStatement() {
    final start = _expect(.tryWord), body = _block(), from = _items.length;
    while (_kind == .onWord || _kind == .catchWord) {
      _push(_catchClause());
    }
    final clauses = _list(from);
    if (clauses == .none && _kind != .finallyWord) {
      _fail("expected 'on', 'catch' or 'finally'");
    }
    final last = _take(.finallyWord) ? _block() : Node.none;
    final parts = _tree.addRecord(last.index, clauses.index);
    return _tree.add(.tryStatement, start, body.index, parts.index);
  }

  Node _catchClause() {
    final start = _place;
    final type = _take(.onWord) ? _type() : Node.none;
    var exception = Node.none, trace = Node.none;
    if (_take(.catchWord)) {
      _expect(.openParen);
      exception = _tree.add(.name, _place, _name().index);
      if (_take(.comma) && _kind != .closeParen) {
        trace = _tree.add(.name, _place, _name().index);
        _take(.comma);
      }
      _expect(.closeParen);
    }
    final parts = _tree.addRecord(type.index, exception.index, trace.index);
    return _tree.add(.catchClause, start, parts.index, _block().index);
  }
}
