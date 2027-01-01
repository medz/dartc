part of '../parser.dart';

extension on Parser {
  /// A type. In a [isTest], what follows can be a conditional expression, whose
  /// question mark is not one of the type, or a comparison with `<`. The name of
  /// what is [declared] can be `Function`.
  Node _type({bool isTest = false, bool declared = false}) {
    final start = _place;
    var type = switch (_kind) {
      .voidWord => _void(),
      .openParen => _recordType(),
      .functionWord when _startsParameters(_at + 1) => Node.none,
      _ => _typeName(isTest: isTest),
    };
    while (true) {
      if (_kind == .question && !type.isNone) {
        if (_tree.kind(type) == .voidType) _fail("'void' cannot be nullable");
        if (_tree.kind(type) == .nullableType) break;
        if (isTest && _isConditional) break;
        _advance();
        type = _add(.nullableType, start, type);
      } else if (_kind == .functionWord && _startsParameters(_at + 1)) {
        if (declared && _namesFunction(_at)) break;
        type = _functionType(type);
      } else {
        break;
      }
    }
    return type;
  }

  Node _typeNotVoid({bool isTest = false}) {
    final type = _type(isTest: isTest);
    if (_tree.kind(type) == .voidType) _fail("'void' is not allowed here");
    return type;
  }

  Node _void() {
    final start = _expect(.voidWord);
    return _add(.voidType, start);
  }

  /// The name of a type with its type arguments, if any.
  Node _typeName({bool isTest = false}) {
    if (!_namesType(_kind)) _fail('expected a type');
    final start = _place, first = _name();
    if (_kind == .period && _ahead().isName) {
      _advance();
      final name = _tree.addRecord(first.index, _name().index);
      final arguments = _typeArguments(isTest: isTest);
      return _tree.add(.prefixedType, start, name.index, arguments.index);
    }
    final arguments = _typeArguments(isTest: isTest);
    return _tree.add(.namedType, start, first.index, arguments.index);
  }

  Place _typeArguments({bool isTest = false}) {
    if (_kind != .less || isTest && _skipTypeArguments(_at) < 0) return .none;
    _advance();
    final from = _items.length;
    do {
      _push(_type());
    } while (_take(.comma));
    _expect(.greater);
    return _list(from);
  }

  Node _functionType(Node result) {
    final start = _expect(.functionWord), types = _typeParameters();
    final parameters = _parameters(ofType: true);
    final parts = _tree.addRecord(types.index, parameters.index);
    return _tree.add(.functionType, start, result.index, parts.index);
  }

  Node _recordType() {
    final start = _expect(.openParen), from = _items.length;
    _since(3, 0, start);
    while (_kind != .closeParen && _kind != .openBrace) {
      _push(_typeField(.none));
      if (!_take(.comma)) break;
      if (_kind == .closeParen) return _endRecordType(start, from);
    }
    if (_items.length == from + 1 && _kind == .closeParen) {
      _fail("a record type with one field needs a ','");
    }
    if (_take(.openBrace)) {
      do {
        if (_kind == .closeBrace) break;
        _push(_typeField(.named));
      } while (_take(.comma));
      _expect(.closeBrace);
    }
    return _endRecordType(start, from);
  }

  Node _endRecordType(int start, int from) {
    _expect(.closeParen);
    final fields = _list(from);
    _checkFields(fields, isType: true);
    return _tree.add(.recordType, start, fields.index);
  }

  Node _typeField(Modifiers modifiers) {
    final annotations = _annotations(), type = _type(), start = _place;
    final hasName = _kind.isName || modifiers.has(.named);
    final name = hasName ? _name() : NameId.none;
    final parts = _tree.addRecord(modifiers.bits, type.index, 0);
    final field = _tree.add(.parameter, start, name.index, parts.index);
    return _annotate(field, annotations);
  }

  Place _typeParameters() {
    if (_kind != .less) return .none;
    _advance();
    final from = _items.length;
    do {
      final annotations = _annotations(), start = _place;
      final name = _typeIdentifier();
      final bound = _take(.extendsWord) ? _typeNotVoid() : Node.none;
      final node = _tree.add(.typeParameter, start, name.index, bound.index);
      _push(_annotate(node, annotations));
    } while (_take(.comma));
    _expect(.greater);
    return _list(from);
  }

  /// The types behind [word], if it is next.
  Place _types(Token word) {
    if (!_take(word)) return .none;
    final from = _items.length;
    do {
      _push(_type());
    } while (_take(.comma));
    return _list(from);
  }
}
