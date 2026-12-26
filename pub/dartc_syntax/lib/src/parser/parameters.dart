part of '../parser.dart';

extension on Parser {
  /// The parameters of a function, or those [ofType] of a function type, which
  /// can leave out names instead of types.
  Place _parameters({bool ofType = false}) {
    _expect(.openParen);
    final from = _items.length;
    while (_kind != .closeParen) {
      final group = switch (_kind) {
        .openBracket => Modifiers.optional,
        .openBrace => Modifiers.named,
        _ => Modifiers.none,
      };
      if (group == .none) {
        _push(_parameter(group, ofType));
        if (!_take(.comma)) break;
      } else {
        _parameterGroup(group, ofType);
        break;
      }
    }
    _expect(.closeParen);
    return _list(from);
  }

  void _parameterGroup(Modifiers group, bool ofType) {
    final close = _kind == .openBrace ? Token.closeBrace : Token.closeBracket;
    _advance();
    do {
      _push(_parameter(group, ofType));
    } while (_take(.comma) && _kind != close);
    _expect(close);
  }

  Node _parameter(Modifiers group, bool ofType) {
    final annotations = _annotations();
    var modifiers = group;
    if (group == .named && _kind == .requiredWord && _isModifier) {
      _advance();
      modifiers |= .isRequired;
    }
    if (_kind == .covariantWord && _isModifier) {
      _advance();
      modifiers |= .covariant;
    }
    if (_take(.finalWord)) {
      // Where this declares no field, it only tells that nothing sets it.
      modifiers |= _version.hasPrimaryConstructors ? .isFinal : .isConst;
    } else if (_take(.varWord) && _version.hasPrimaryConstructors) {
      modifiers |= .isVar;
    }
    var type = Node.none;
    if (ofType) {
      type = _type();
    } else if (_startsDeclaredType) {
      type = _type(declared: true);
    }
    if (_kind == .thisWord || _kind == .superWord) {
      if (_kind == .superWord) _since(2, 17, _place);
      modifiers |= _kind == .thisWord ? .isThis : .isSuper;
      _advance();
      _expect(.period);
    }
    final start = _place;
    final isNameless = ofType && group != .named && !_kind.isName;
    final name = isNameless ? NameId.none : _name();
    if (group == .named && modifiers.has(.isThis) && _names.isPrivate(name)) {
      _since(3, 12, start);
    }
    if (!ofType && _startsParameters(_at)) type = _parameterFunction(type);
    final hasDefault =
        group != .none &&
        (_take(.assign) ||
            group == .named && _version.hasColonDefaults && _take(.colon));
    final value = hasDefault ? _expression() : Node.none;
    final parts = _tree.addRecord(modifiers.bits, type.index, value.index);
    final node = _tree.add(.parameter, start, name.index, parts.index);
    return _annotate(node, annotations);
  }

  /// Whether a type is next, with what it is the type of behind.
  bool get _startsDeclaredType {
    final end = _skipType(_at);
    if (end < 0) return false;
    final next = _kindAt(end);
    if (next.isName || next == .thisWord || next == .superWord) return true;
    final result = _skipResultType(_at);
    return result > _at && _namesFunction(result);
  }

  /// The type of a parameter that is declared as a function is.
  Node _parameterFunction(Node result) {
    final start = _place, types = _typeParameters();
    final parts = _tree.addRecord(types.index, _parameters().index);
    final type = _tree.add(.functionType, start, result.index, parts.index);
    return _take(.question) ? _add(.nullableType, start, type) : type;
  }

  /// The annotations that are next. The arguments of one follow it closely.
  Place _annotations() {
    if (_kind != .at) return .none;
    final from = _items.length;
    while (_kind == .at) {
      final start = _place;
      _advance();
      final constructor = _annotation();
      final hasTypes = _kindAt(_at - 1) == .greater;
      if (hasTypes) _since(2, 14, start);
      if (_kind == .openParen && _touches(_at)) {
        final arguments = _arguments(.none);
        _push(
          _tree.add(.create, start, constructor.index, arguments.place.index),
        );
      } else {
        _push(constructor);
      }
    }
    return _list(from);
  }

  /// The constant of an annotation, or its constructor. A name alone is that of
  /// a variable, which can be a built-in identifier.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L8369-L8373)
  Node _annotation() {
    final isAlone = switch (_ahead()) {
      .period || .less => false,
      .openParen => !_touches(_at + 1),
      _ => true,
    };
    if (!isAlone) return _constructor();
    final start = _place, name = _name();
    final type = _tree.add(.namedType, start, name.index, Place.none.index);
    return _tree.add(.constructorName, start, type.index, NameId.none.index);
  }

  Node _annotate(Node node, Place annotations) {
    if (annotations != .none) _tree.annotate(node, annotations);
    return node;
  }

  /// The name of a constructor with its class: `C`, `C<T>.name`, `p.C.name`.
  Node _constructor() {
    final start = _place, type = _typeName();
    final name = _take(.period) ? _constructorName() : NameId.none;
    return _tree.add(.constructorName, start, type.index, name.index);
  }
}
