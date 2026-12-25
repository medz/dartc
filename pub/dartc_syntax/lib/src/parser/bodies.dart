part of '../parser.dart';

extension on Parser {
  /// The body that is next, with the words in front of it.
  ({Node body, Modifiers modifiers}) _body(_Owner owner) {
    final start = _place;
    var modifiers = Modifiers.none;
    if (_kind == .asyncWord) {
      _advance();
      modifiers = .isAsync;
      if (_take(.star)) modifiers |= .generator;
    } else if (_kind == .syncWord) {
      _advance();
      _expect(.star);
      modifiers = .generator;
    } else if (owner == .member && _take(.semicolon)) {
      return (body: _add(.noBody, start), modifiers: modifiers);
    }
    if (owner == .member && _skipsBodies) {
      return (body: _skipBody(start), modifiers: modifiers);
    }
    final isAsync = _isAsync, isGenerator = _isGenerator;
    final allowsFunctions = _allowsFunctions, colons = _colons;
    _isAsync = modifiers.has(.isAsync);
    _isGenerator = modifiers.has(.generator);
    if (_kind == .openBrace) {
      _allowsFunctions = true;
      _colons = 0;
    }
    final body = _kind == .openBrace ? _block() : _arrow(owner);
    _isAsync = isAsync;
    _isGenerator = isGenerator;
    _allowsFunctions = allowsFunctions;
    _colons = colons;
    return (body: body, modifiers: modifiers);
  }

  Node _arrow(_Owner owner) {
    if (_kind != .arrow) _fail('The body of a function has to be here.');
    if (_isGenerator) _fail('The body of a generator is in braces.');
    final start = _expect(.arrow), value = _expression();
    if (owner != .closure) _expect(.semicolon);
    return _add(.expressionBody, start, value);
  }

  /// Steps over a body that starts at the place [start].
  Node _skipBody(int start) {
    if (_kind == .openBrace) {
      _goTo(_tokens.closing(_at));
    } else {
      if (_kind != .arrow) _fail('The body of a function has to be here.');
      while (_kind != .semicolon) {
        switch (_kind) {
          case .openParen || .openBracket || .openBrace || .stringHead:
            _goTo(_tokens.closing(_at) + 1);
          case .endOfFile || .closeBrace:
            _fail("';' has to be here.");
          default:
            _advance();
        }
      }
    }
    final end = _place + 1;
    _advance();
    return _tree.add(.skippedBody, start, start, end);
  }

  Node _block() {
    final start = _expect(.openBrace), from = _items.length;
    while (_kind != .closeBrace) {
      _push(_statement());
    }
    _advance();
    return _tree.add(.block, start, _list(from).index);
  }
}
