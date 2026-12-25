part of '../parser.dart';

extension on Parser {
  /// The arguments in parentheses, behind the type arguments [types].
  Arguments _arguments(Place types) {
    _expect(.openParen);
    final allowsFunctions = _allowsFunctions, colons = _colons;
    _allowsFunctions = true;
    _colons = 0;
    final from = _items.length;
    var hasNames = false;
    while (_kind != .closeParen) {
      final isNamed = _kind.isName && _ahead() == .colon;
      if (hasNames && !isNamed) _since(2, 17, _place);
      hasNames |= isNamed;
      _push(_argument());
      if (!_take(.comma)) break;
    }
    _expect(.closeParen);
    _allowsFunctions = allowsFunctions;
    _colons = colons;
    return Arguments(_tree.addRecord(types.index, _list(from).index));
  }

  /// An argument or the field of a record.
  Node _argument() {
    if (!_kind.isName || _ahead() != .colon) return _expression();
    final start = _place, name = _name();
    _advance();
    final value = _expression();
    return _tree.add(.named, start, name.index, value.index);
  }

  /// What is in parentheses: an expression or a record.
  Node _parentheses() {
    final start = _expect(.openParen), from = _items.length;
    final isNamed = _kind.isName && _ahead() == .colon;
    if (_kind != .closeParen) {
      final first = _within(_argument);
      if (!isNamed && _take(.closeParen)) {
        return _add(.parenthesized, start, first);
      }
      _push(first);
      while (_take(.comma) && _kind != .closeParen) {
        _push(_within(_argument));
      }
    }
    _expect(.closeParen);
    _since(3, 0, start);
    final fields = _list(from);
    _checkFields(fields, isType: false);
    return _tree.add(.record, start, fields.index);
  }
}
