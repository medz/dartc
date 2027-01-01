part of '../parser.dart';

extension on Parser {
  Node _doLoop() {
    final start = _expect(.doWord), body = _statement();
    _expect(.whileWord);
    return _end(_add(.doLoop, start, body, _condition()));
  }

  Node _loop({required bool isElement}) {
    final start = _place, isAwaiting = _take(.awaitWord);
    if (isAwaiting && !_isAsync) {
      _fail("'await' needs an async function", start);
    }
    _expect(.forWord);
    _expect(.openParen);
    final first = _loopStart();
    final Place parts;
    final isIn = _take(.inWord);
    if (isIn) {
      final isVariable = switch (_tree.kind(first)) {
        .loopVariable || .name => true,
        .declareFinal || .declareVar => _tree.rightNode(first).isNone,
        _ => false,
      };
      if (!isVariable) _fail("only one variable is allowed before 'in'");
      parts = _tree.addRecord(first.index, _within(_expression).index);
    } else {
      if (isAwaiting) _fail("expected 'in'");
      _expect(.semicolon);
      final condition = _kind == .semicolon ? Node.none : _expression();
      _expect(.semicolon);
      final from = _items.length;
      // The grammar has no comma after the last update. It is taken all the
      // same, as it is after the last argument: package:pdf needs one that has
      // it, and no program means something else without it.
      // [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L8498)
      while (_kind != .closeParen) {
        _push(_expression());
        if (!_take(.comma)) break;
      }
      final updates = _list(from);
      parts = _tree.addRecord(first.index, condition.index, updates.index);
    }
    _expect(.closeParen);
    final body = isElement ? _element() : _statement();
    final kind = !isIn
        ? Kind.forLoop
        : isAwaiting
        ? Kind.awaitForIn
        : Kind.forIn;
    return _tree.add(kind, start, parts.index, body.index);
  }

  /// What is in front of the first semicolon or of `in`.
  Node _loopStart() {
    if (_kind == .semicolon) return .none;
    final start = _place;
    if (!_startsDeclaration) return _expression();
    final annotations = _annotations(), modifiers = _variableModifiers();
    if (_startsPatternOf(modifiers)) {
      final pattern = _declaredPattern(), kind = _patternKind(modifiers);
      final value = _take(.assign) ? _expression() : Node.none;
      return _add(kind, start, pattern, value);
    }
    final type = _startsTypedName ? _type() : Node.none;
    _requireDeclaring(modifiers, type, start);
    if (_ahead() != .inWord) {
      return _annotate(_variables(start, modifiers, type), annotations);
    }
    // Each value of the loop is one that the variable gets at run time.
    // [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L18552-L18564)
    if (modifiers.has(.isConst)) _fail("a loop variable can't be const", start);
    final parts = _tree.addRecord(modifiers.bits, type.index), place = _place;
    final name = _name();
    final node = _tree.add(.loopVariable, place, parts.index, name.index);
    return _annotate(node, annotations);
  }
}
