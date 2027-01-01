part of '../parser.dart';

/// Tells constructs apart that start alike, without reading them. A place is
/// that of a token, and -1 tells that nothing fits.
extension on Parser {
  /// The place behind the type at [at], up to the first function type.
  int _skipResultType(int at) => switch (_kindAt(at)) {
    .voidWord => at + 1,
    .openParen => _skipRecordType(at),
    .functionWord when _startsParameters(at + 1) => at,
    final kind when _namesType(kind) => _skipTypeName(at),
    _ => -1,
  };

  /// The place behind the type at [at].
  int _skipType(int at) {
    var end = _skipResultType(at);
    while (end >= 0) {
      final next = _kindAt(end);
      if (next == .question && end > at) {
        end++;
      } else if (next == .functionWord && _startsParameters(end + 1)) {
        end = _skipParameters(end + 1);
      } else {
        break;
      }
    }
    return end;
  }

  int _skipTypeName(int at) {
    var end = at + 1;
    if (_kindAt(end) == .period && _kindAt(end + 1).isName) end += 2;
    return _kindAt(end) == .less ? _skipTypeArguments(end) : end;
  }

  int _skipTypeArguments(int at) {
    var end = at;
    do {
      end = _skipType(end + 1);
      if (end < 0) return -1;
    } while (_kindAt(end) == .comma);
    return _kindAt(end) == .greater ? end + 1 : -1;
  }

  int _skipRecordType(int at) {
    final close = _tokens.closing(at);
    var end = at + 1, isNamed = false, count = 0;
    while (end < close) {
      if (_kindAt(end) == .openBrace && !isNamed) {
        isNamed = true;
        end++;
      }
      end = _skipAnnotations(end);
      if (end >= 0) end = _skipType(end);
      if (end < 0) return -1;
      count++;
      if (_kindAt(end).isName) {
        end++;
      } else if (isNamed) {
        return -1;
      }
      if (_kindAt(end) == .comma) {
        end++;
      } else if (count == 1 && !isNamed) {
        return -1;
      }
      if (isNamed && _kindAt(end) == .closeBrace) end++;
      if (_kindAt(end - 1) != .comma && end != close) {
        if (_kindAt(end - 1) != .closeBrace) return -1;
      }
    }
    return close + 1;
  }

  int _skipAnnotations(int at) {
    var end = at;
    while (_kindAt(end) == .at) {
      end += 2;
      while (_kindAt(end) == .period || _kindAt(end) == .less) {
        end = _kindAt(end) == .less ? _skipTypeArguments(end) : end + 2;
        if (end < 0) return -1;
      }
      if (_kindAt(end) == .openParen && _touches(end)) {
        end = _tokens.closing(end) + 1;
      }
    }
    return end;
  }

  /// Whether type parameters or parameters start at [at].
  bool _startsParameters(int at) =>
      _kindAt(at) == .openParen || _kindAt(at) == .less;

  /// The place behind the type parameters, if any, and the parameters at [at].
  int _skipParameters(int at) {
    var open = at;
    if (_kindAt(at) == .less) {
      open = _skipTypeParameters(at);
      if (open < 0) return -1;
    }
    return _kindAt(open) == .openParen ? _tokens.closing(open) + 1 : -1;
  }

  /// Whether the `Function` at [at] is the name of a function, or of a parameter
  /// that is declared as one is.
  bool _namesFunction(int at) {
    if (_kindAt(at) != .functionWord) return false;
    final end = _skipParameters(at + 1);
    return end >= 0 &&
        switch (_kindAt(end)) {
          .question || .thisWord || .superWord => false,
          final next => !next.isName,
        };
  }

  int _skipTypeParameters(int at) {
    var end = at;
    do {
      end = _skipAnnotations(end + 1);
      if (end < 0 || !_kindAt(end).isName) return -1;
      end++;
      if (_kindAt(end) == .extendsWord) {
        end = _skipType(end + 1);
        if (end < 0) return -1;
      }
    } while (_kindAt(end) == .comma);
    return _kindAt(end) == .greater ? end + 1 : -1;
  }

  /// Whether the type parameters or parameters at [at] are those of a function
  /// with its body behind them.
  bool _startsFunction(int at) {
    final end = _skipParameters(at);
    if (end < 0) return false;
    return switch (_kindAt(end)) {
      .arrow || .openBrace || .asyncWord || .syncWord => true,
      _ => false,
    };
  }

  /// Whether a type and a name are next.
  bool get _startsTypedName {
    final end = _skipType(_at);
    return end >= 0 && _kindAt(end).isName;
  }

  /// Whether the word that is next is in front of a declaration, instead of
  /// the name of one.
  bool get _isModifier {
    final next = _ahead();
    if (next.isName) return true;
    return switch (next) {
      .voidWord || .finalWord || .varWord || .constWord => true,
      .thisWord || .superWord || .newWord || .classWord => true,
      .openParen => _startsRecordTypeAt(_at + 1),
      _ => false,
    };
  }

  /// Whether the parentheses at [at] are a type with a name behind.
  bool _startsRecordTypeAt(int at) {
    final end = _skipType(at);
    return end >= 0 && _kindAt(end).isName;
  }

  /// Whether the `<` that is next starts the type arguments of what is in
  /// front of it. The token behind them decides.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.15/constructor-tearoffs/feature-specification.md#L438-L470)
  bool get _startsTypeArguments {
    final end = _skipTypeArguments(_at);
    if (end < 0) return false;
    return switch (_kindAt(end)) {
      .openParen || .period || .equal || .notEqual => true,
      .closeParen || .closeBracket || .closeBrace || .semicolon => true,
      .colon || .comma || .stringMiddle || .stringTail => true,
      _ => false,
    };
  }

  /// Whether the pattern that is next is one that values are assigned to.
  bool get _startsPatternAssignment {
    final close = switch (_kind) {
      .openParen || .openBracket || .openBrace => _tokens.closing(_at),
      .less => _closingLiteral(_skipTypeArguments(_at)),
      .identifier => switch (_ahead()) {
        .openParen => _tokens.closing(_at + 1),
        .period || .less => _closingObject(_skipTypeName(_at)),
        _ => -1,
      },
      _ => -1,
    };
    return close >= 0 && _kindAt(close + 1) == .assign;
  }

  int _closingLiteral(int at) =>
      at >= 0 && (_kindAt(at) == .openBracket || _kindAt(at) == .openBrace)
      ? _tokens.closing(at)
      : -1;

  int _closingObject(int at) =>
      at >= 0 && _kindAt(at) == .openParen ? _tokens.closing(at) : -1;

  /// Whether the question mark that is next is that of a conditional
  /// expression. Where it can also be part of a type or of an index, it is that
  /// of a conditional expression if one can be read.
  bool get _isConditional {
    if (!_startsExpression(_ahead())) return false;
    final at = _at, items = _items.length, tree = _tree;
    final allowsFunctions = _allowsFunctions, colons = _colons;
    final isAsync = _isAsync, isGenerator = _isGenerator;
    var isConditional = true;
    if (tree != _trial) _tree = _trial..clear(tree.source);
    try {
      _advance();
      _colons++;
      _expression(cascades: false);
      _expect(.colon);
      for (_colons = colons; _colons > 0; _colons--) {
        _expression(cascades: false);
        _expect(.colon);
      }
    } on SyntaxFailure {
      isConditional = false;
    }
    _allowsFunctions = allowsFunctions;
    _colons = colons;
    _isAsync = isAsync;
    _isGenerator = isGenerator;
    _items.length = items;
    _tree = tree;
    _goTo(at);
    return isConditional;
  }
}

bool _namesType(Token kind) =>
    kind.isTypeName || kind == .dynamicWord || kind == .functionWord;

bool _startsExpression(Token kind) => switch (kind) {
  .integer || .hexadecimal || .floating || .string || .stringHead => true,
  .openParen || .openBracket || .openBrace || .less || .hash => true,
  .period || .minus || .not || .tilde || .increment || .decrement => true,
  .constWord || .falseWord || .newWord || .nullWord || .superWord => true,
  .switchWord || .thisWord || .throwWord || .trueWord => true,
  _ => kind.isName,
};
