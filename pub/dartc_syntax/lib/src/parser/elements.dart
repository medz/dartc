part of '../parser.dart';

extension on Parser {
  /// A list, a set or a map.
  Node _collection() {
    final start = _place, types = _typeArguments();
    final isList = _kind == .openBracket;
    if (!isList && _kind != .openBrace) _fail('Elements have to be here.');
    final close = isList ? Token.closeBracket : Token.closeBrace;
    _advance();
    final from = _items.length;
    while (_kind != close) {
      _push(_within(_element));
      if (!_take(.comma)) break;
    }
    _expect(close);
    return _tree.add(
      isList ? .list : .setOrMap,
      start,
      types.index,
      _list(from).index,
    );
  }

  Node _element() {
    final start = _place;
    switch (_kind) {
      case .ifWord:
        return _branch(isElement: true);
      case .forWord:
        return _loop(isElement: true);
      case .awaitWord when _ahead() == .forWord:
        return _loop(isElement: true);
      case .spread || .nullSpread:
        final kind = _kind == .spread ? Kind.spread : Kind.nullSpread;
        _advance();
        return _add(kind, start, _expression());
      default:
        final key = _nullAware();
        if (_kind != .colon) return key;
        _advance();
        return _add(.mapEntry, start, key, _nullAware());
    }
  }

  Node _nullAware() {
    final start = _place;
    if (_kind == .question) _since(3, 8, start);
    return _take(.question)
        ? _add(.nullAware, start, _expression())
        : _expression();
  }
}
