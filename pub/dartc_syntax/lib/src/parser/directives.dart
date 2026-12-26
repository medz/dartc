part of '../parser.dart';

extension on Parser {
  Node _unit() {
    final from = _items.length;
    Kind? last;
    while (_startsDirective) {
      final start = _place, node = _directive(), kind = _tree.kind(node);
      final canFollow = switch (kind) {
        _ when last == .partOf => false,
        .library || .partOf => last == null,
        .part => true,
        _ => last != .part,
      };
      if (!canFollow) {
        _fail(
          "directives must come first, 'library', imports and exports before parts",
          start,
        );
      }
      last = kind;
      _push(node);
    }
    final directives = _list(from);
    while (_kind != .endOfFile) {
      _push(_declaration());
    }
    return _tree.add(.unit, 0, directives.index, _list(from).index);
  }

  bool get _startsDirective {
    final at = _skipAnnotations(_at), next = _kindAt(at + 1);
    return switch (_kindAt(at)) {
      .importWord || .exportWord => _isText(next),
      .partWord => _isText(next) || next == .ofWord,
      .libraryWord => next.isName || next == .semicolon,
      _ => false,
    };
  }

  static bool _isText(Token kind) => kind == .string || kind == .stringHead;

  Node _directive() {
    final annotations = _annotations(), start = _place;
    final Node node;
    switch (_kind) {
      case .libraryWord:
        _advance();
        if (_kind == .semicolon) _since(2, 19, start);
        final name = _kind == .semicolon ? NameId.none : _periodName();
        node = _tree.add(.library, start, name.index);
      case .partWord:
        _advance();
        node = _take(.ofWord) ? _partOf(start) : _add(.part, start, _string());
      default:
        final kind = _kind == .importWord ? Kind.import : Kind.export;
        _advance();
        node = _import(kind, start);
    }
    return _annotate(_end(node), annotations);
  }

  Node _partOf(int start) => _isText(_kind)
      ? _add(.partOf, start, _string())
      : _tree.add(.partOf, start, 0, _periodName().index);

  Node _import(Kind kind, int start) {
    final source = _string(), from = _items.length;
    while (_kind == .ifWord) {
      _push(_configuration());
    }
    final configurations = _list(from);
    var modifiers = Modifiers.none, prefix = NameId.none;
    if (kind == .import && _take(.deferredWord)) {
      modifiers = .deferred;
      if (_kind != .asWord) _fail("expected 'as'");
    }
    if (kind == .import && _take(.asWord)) prefix = _typeIdentifier();
    while (_kind == .showWord || _kind == .hideWord) {
      _push(_combinator());
    }
    final parts = _tree.addRecord(
      modifiers.bits,
      prefix.index,
      configurations.index,
      _list(from).index,
    );
    return _tree.add(kind, start, source.index, parts.index);
  }

  Node _configuration() {
    final start = _expect(.ifWord);
    _expect(.openParen);
    final name = _periodName();
    final value = _take(.equal) ? _string() : Node.none;
    _expect(.closeParen);
    final parts = _tree.addRecord(value.index, _string().index);
    return _tree.add(.configuration, start, name.index, parts.index);
  }

  Node _combinator() {
    final start = _place, kind = _kind == .showWord ? Kind.show : Kind.hide;
    _advance();
    final from = _items.length;
    do {
      _items.add(_name().index);
    } while (_take(.comma));
    return _tree.add(kind, start, _list(from).index);
  }
}
