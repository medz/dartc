part of '../parser.dart';

extension on Parser {
  Node _switchStatement() {
    final start = _expect(.switchWord), value = _condition();
    _expect(.openBrace);
    final from = _items.length;
    var isLast = false;
    while (_kind != .closeBrace) {
      if (isLast) _fail("There are no more cases behind 'default'.");
      final member = _switchMember(), heads = _tree.leftPlace(member);
      _push(member);
      for (var i = 0; i < _tree.count(heads); i++) {
        final head = _tree.itemNode(heads, i);
        if (isLast) {
          _fail("'default' has to be the last one.", _tree.start(head));
        }
        isLast = _tree.kind(head) == .defaultHead;
      }
    }
    _advance();
    final members = _list(from);
    return _tree.add(.switchStatement, start, value.index, members.index);
  }

  Node _switchMember() {
    final start = _place, from = _items.length;
    while (_startsHead) {
      _push(_head());
    }
    final heads = _list(from);
    if (heads == .none) _fail("'case' or 'default' has to be here.");
    while (_kind != .closeBrace && !_startsHead) {
      _push(_statement());
    }
    return _tree.add(.switchMember, start, heads.index, _list(from).index);
  }

  /// Whether `case` or `default` is next, with labels in front of it.
  bool get _startsHead {
    var at = _at;
    while (_kindAt(at).isName && _kindAt(at + 1) == .colon) {
      at += 2;
    }
    return _kindAt(at) == .caseWord || _kindAt(at) == .defaultWord;
  }

  Node _head() {
    final start = _place;
    final Node head;
    switch (_kind) {
      case .caseWord:
        _advance();
        _colons++;
        final pattern = _version.hasPatterns
            ? _guarded()
            : _constantPattern(_expression());
        head = _add(.caseHead, start, pattern);
        _colons--;
      case .defaultWord:
        head = _literal(.defaultHead);
      default:
        head = _tree.add(.label, start, _name().index);
    }
    _expect(.colon);
    return head;
  }
}
