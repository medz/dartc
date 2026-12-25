import 'package:dartc_syntax/dartc_syntax.dart';

/// Writes a tree as the tokens it was read from, without commas and
/// semicolons, and with marks around what belongs together. A literal is
/// the place where it starts.
final class Printer(final Tree _tree, final Names _names) {
  final tokens = <String>[];

  /// What is in front of the section of a cascade.
  String _dots = '..';

  void _write(String text) => tokens.addAll(text.split(' '));
  void _nameOf(NameId name) => tokens.add(_names.text(name));
  void _literal(int start) => tokens.add('@$start');

  void _marked(String mark, void Function() write) {
    tokens.add('⟨$mark');
    write();
    tokens.add('⟩');
  }

  void _all(Place list, [void Function(Node)? write]) {
    for (var i = 0; i < _tree.count(list); i++) {
      (write ?? print)(_tree.itemNode(list, i));
    }
  }

  void _names_(Place list) {
    for (var i = 0; i < _tree.count(list); i++) {
      _nameOf(NameId(_tree.item(list, i)));
    }
  }

  void _in(String open, Place list, String close) {
    _write(open);
    _all(list);
    _write(close);
  }

  void _types(Place list) {
    if (list != .none) _in('<', list, '>');
  }

  void _arguments(Place place) {
    final arguments = Arguments(place);
    _types(arguments.types(_tree));
    _in('(', arguments.values(_tree), ')');
  }

  void _maybe(String text, Node node) {
    if (node.isNone) return;
    _write(text);
    print(node);
  }

  void print(Node node) {
    if (node.isNone) return;
    _all(_tree.annotations(node), _annotation);
    final kind = _tree.kind(node);
    if (kind.index < Kind.namedType.index) {
      _expression(node, kind);
    } else if (kind.index < Kind.typeParameter.index) {
      _marked('t', () => _type(node, kind));
    } else if (kind.index < Kind.library.index) {
      _declaration(node, kind);
    } else if (kind.index < Kind.block.index) {
      _outer(node, kind);
    } else if (kind.index < Kind.orPattern.index) {
      _statement(node, kind);
    } else {
      _pattern(node, kind);
    }
  }

  void _annotation(Node node) {
    _write('@');
    if (_tree.kind(node) == .create) {
      print(_tree.leftNode(node));
      _arguments(_tree.rightPlace(node));
    } else {
      print(node);
    }
  }

  static const _binary = {
    Kind.ifNull: '??', Kind.either: '||', Kind.both: '&&', //
    Kind.equal: '==', Kind.notEqual: '!=', Kind.less: '<', Kind.greater: '>',
    Kind.lessEqual: '<=', Kind.greaterEqual: '>=', Kind.or: '|', Kind.xor: '^',
    Kind.and: '&', Kind.shiftLeft: '<<', Kind.shiftRight: '>>',
    Kind.shiftRightUnsigned: '>>>', Kind.add: '+', Kind.subtract: '-',
    Kind.multiply: '*', Kind.divide: '/', Kind.modulo: '%',
    Kind.truncatingDivide: '~/', Kind.isType: 'is', Kind.isNotType: 'is !',
    Kind.asType: 'as', Kind.assign: '=', Kind.assignIfNull: '??=',
    Kind.assignOr: '|=', Kind.assignXor: '^=', Kind.assignAnd: '&=',
    Kind.assignShiftLeft: '<<=', Kind.assignShiftRight: '>>=',
    Kind.assignShiftRightUnsigned: '>>>=', Kind.assignAdd: '+=',
    Kind.assignSubtract: '-=', Kind.assignMultiply: '*=',
    Kind.assignDivide: '/=', Kind.assignModulo: '%=',
    Kind.assignTruncatingDivide: '~/=', Kind.assignPattern: '=',
  };

  static const _prefix = {
    Kind.negate: '-', Kind.complement: '~', Kind.not: '!', //
    Kind.increment: '++', Kind.decrement: '--', Kind.awaiting: 'await',
    Kind.throwing: 'throw',
  };

  void _expression(Node node, Kind kind) {
    final left = _tree.leftNode(node), right = _tree.rightNode(node);
    if (_binary[kind] case final operator?) {
      return _marked('e', () {
        print(left);
        _write(operator);
        print(right);
      });
    }
    if (_prefix[kind] case final operator?) {
      return _marked('e', () {
        _write(operator);
        print(left);
      });
    }
    switch (kind) {
      case .name:
        _nameOf(_tree.leftName(node));
      case .integer || .floating || .string || .nullLiteral:
      case .trueLiteral || .falseLiteral:
        _literal(_tree.start(node));
      case .interpolation:
        final parts = _tree.leftPlace(node);
        for (var i = 0; i < _tree.count(parts); i++) {
          i.isEven
              ? _literal(_tree.item(parts, i))
              : print(_tree.itemNode(parts, i));
        }
      case .adjacentStrings:
        _all(_tree.leftPlace(node));
      case .symbol:
        _write('#');
        _nameOf(_tree.leftName(node));
      case .thisExpression:
        _write('this');
      case .superExpression:
        _write('super');
      case .list || .setOrMap:
        _types(_tree.leftPlace(node));
        final (open, close) = kind == .list ? ('[', ']') : ('{', '}');
        _in(open, _tree.rightPlace(node), close);
      case .record:
        _in('(', _tree.leftPlace(node), ')');
      case .named:
        _nameOf(_tree.leftName(node));
        _maybe(':', right);
      case .mapEntry:
        print(left);
        _maybe(':', right);
      case .spread || .nullSpread:
        _maybe(kind == .spread ? '...' : '...?', left);
      case .nullAware:
        _maybe('?', left);
      case .parenthesized:
        _maybe('(', left);
        _write(')');
      case .constant:
        _maybe('const', left);
      case .create:
        if (_tree.source[_tree.start(node)] == 0x6e) _write('new');
        print(left);
        _arguments(_tree.rightPlace(node));
      case .constructorName:
        _unmarkedType(left);
        if (_tree.right(node) != 0) {
          _write('.');
          _nameOf(_tree.rightName(node));
        }
      default:
        _selected(node, kind, left, right);
    }
  }

  void _selected(Node node, Kind kind, Node left, Node right) {
    switch (kind) {
      case .shorthand:
        _write('.');
        _nameOf(_tree.leftName(node));
      case .property || .nullProperty:
        print(left);
        if (_tree.kind(left) != .cascadeTarget) {
          _write(kind == .property ? '.' : '?.');
        }
        _nameOf(_tree.rightName(node));
      case .element || .nullElement:
        print(left);
        if (kind == .nullElement) _write('?');
        _maybe('[', right);
        _write(']');
      case .call:
        print(left);
        _arguments(_tree.rightPlace(node));
      case .instantiate:
        print(left);
        _types(_tree.rightPlace(node));
      case .notNull:
        print(left);
        _write('!');
      case .incrementAfter || .decrementAfter:
        _marked('e', () {
          print(left);
          _write(kind == .incrementAfter ? '++' : '--');
        });
      case .conditional:
        final parts = _tree.rightPlace(node);
        _marked('e', () {
          print(left);
          _maybe('?', _tree.nodeAt(parts, 0));
          _maybe(':', _tree.nodeAt(parts, 1));
        });
      case .cascade || .nullCascade:
        _marked('e', () {
          print(left);
          final sections = _tree.rightPlace(node);
          for (var i = 0; i < _tree.count(sections); i++) {
            _dots = i == 0 && kind == .nullCascade ? '?..' : '..';
            print(_tree.itemNode(sections, i));
          }
        });
      case .cascadeTarget:
        _write(_dots);
      case .switchExpression:
        _marked('e', () {
          _maybe('switch (', left);
          _in(') {', _tree.rightPlace(node), '}');
        });
      case .switchCase:
        print(left);
        _maybe('=>', right);
      default:
        throw StateError('$kind');
    }
  }

  void _unmarkedType(Node node) => _type(node, _tree.kind(node));

  void _type(Node node, Kind kind) {
    switch (kind) {
      case .namedType:
        _nameOf(_tree.leftName(node));
        _types(_tree.rightPlace(node));
      case .prefixedType:
        final names = _tree.leftPlace(node);
        _nameOf(NameId(_tree.field(names, 0)));
        _write('.');
        _nameOf(NameId(_tree.field(names, 1)));
        _types(_tree.rightPlace(node));
      case .voidType:
        _write('void');
      case .nullableType:
        _unmarkedType(_tree.leftNode(node));
        _write('?');
      case .functionType:
        print(_tree.leftNode(node));
        _write('Function');
        _signature(_tree.rightPlace(node));
      default:
        _parameters(_tree.leftPlace(node));
    }
  }

  void _signature(Place parts) {
    _types(_tree.placeAt(parts, 0));
    _parameters(_tree.placeAt(parts, 1));
  }

  /// Parameters, or the fields of a record type.
  void _parameters(Place list) {
    _write('(');
    var open = '';
    for (var i = 0; i < _tree.count(list); i++) {
      final node = _tree.itemNode(list, i);
      final modifiers = ParameterParts(_tree.rightPlace(node)).modifiers(_tree);
      if (open == '' && (modifiers.has(.optional) || modifiers.has(.named))) {
        open = modifiers.has(.named) ? '{' : '[';
        _write(open);
      }
      print(node);
    }
    if (open != '') _write(open == '{' ? '}' : ']');
    _write(')');
  }

  static final _words = {
    Modifiers.external: 'external', Modifiers.abstract: 'abstract', //
    Modifiers.static: 'static', Modifiers.covariant: 'covariant',
    Modifiers.late: 'late', Modifiers.isFinal: 'final', Modifiers.isVar: 'var',
    Modifiers.isConst: 'const', Modifiers.factory: 'factory',
    Modifiers.base: 'base', Modifiers.interface: 'interface',
    Modifiers.sealed: 'sealed', Modifiers.mixin: 'mixin',
    Modifiers.isRequired: 'required',
  };

  void _modifiers(Modifiers modifiers) {
    for (final MapEntry(:key, :value) in _words.entries) {
      if (modifiers.has(key)) _write(value);
    }
  }

  void _declaration(Node node, Kind kind) {
    final left = _tree.leftNode(node), right = _tree.rightNode(node);
    switch (kind) {
      case .typeParameter:
        _marked('f', () {
          _nameOf(_tree.leftName(node));
          _maybe('extends', right);
        });
      case .parameter:
        _marked('f', () => _parameter(node));
      case .variables:
        final parts = _tree.leftPlace(node);
        _marked('v', () {
          _modifiers(_tree.modifiersAt(parts, 0));
          print(_tree.nodeAt(parts, 1));
          _all(_tree.rightPlace(node));
        });
      case .variable:
        _nameOf(_tree.leftName(node));
        _maybe('=', right);
      case .function:
        _marked('d', () => _function(node));
      case .constructor:
        _marked('d', () => _constructor(node));
      case .primaryBody:
        _marked('d', () {
          _write('this');
          _initializers(_tree.leftPlace(node));
          print(right);
        });
      case .enumConstant:
        final parts = _tree.rightPlace(node);
        _nameOf(_tree.leftName(node));
        final arguments = Arguments(_tree.placeAt(parts, 1));
        _types(arguments.types(_tree));
        if (_tree.field(parts, 0) case final name when name != 0) {
          _write('.');
          _nameOf(NameId(name));
        }
        if (arguments.values(_tree) case final values when values != .none) {
          _in('(', values, ')');
        }
      case .alias:
        _marked('d', () => _alias(node));
      default:
        assert(left.index >= 0);
        _marked('d', () => _class(node, kind));
    }
  }

  void _parameter(Node node) {
    final parts = ParameterParts(_tree.rightPlace(node));
    final modifiers = parts.modifiers(_tree), type = parts.type(_tree);
    _modifiers(modifiers);
    final function = _ownFunction(type);
    print(function.isNone ? type : _tree.leftNode(function));
    if (modifiers.has(.isThis)) _write('this .');
    if (modifiers.has(.isSuper)) _write('super .');
    if (_tree.left(node) != 0) _nameOf(_tree.leftName(node));
    if (!function.isNone) {
      _signature(_tree.rightPlace(function));
      if (function != type) _write('?');
    }
    _maybe('=', parts.byDefault(_tree));
  }

  /// The type of a parameter that is declared as a function is.
  Node _ownFunction(Node type) {
    final inner = _tree.kind(type) == .nullableType
        ? _tree.leftNode(type)
        : type;
    final isOwn =
        _tree.kind(inner) == .functionType &&
        _tree.source[_tree.start(inner)] != 0x46;
    return isOwn ? inner : .none;
  }

  void _function(Node node) {
    final parts = FunctionParts(_tree.rightPlace(node));
    final modifiers = parts.modifiers(_tree);
    _modifiers(modifiers);
    print(parts.result(_tree));
    if (modifiers.has(.getter)) _write('get');
    if (modifiers.has(.setter)) _write('set');
    if (modifiers.has(.operator)) _write('operator');
    final name = _tree.leftName(node);
    if (name != .none) _write(name == .negate ? '-' : _names.text(name));
    _types(parts.typeParameters(_tree));
    if (!modifiers.has(.getter)) _parameters(parts.parameters(_tree));
    _async(modifiers);
    print(parts.body(_tree));
  }

  void _async(Modifiers modifiers) {
    if (modifiers.has(.isAsync)) _write('async');
    if (modifiers.has(.generator)) {
      _write(modifiers.has(.isAsync) ? '*' : 'sync *');
    }
  }

  void _constructor(Node node) {
    final parts = ConstructorParts(_tree.rightPlace(node));
    _modifiers(parts.modifiers(_tree));
    _nameOf(_tree.leftName(node));
    _parameters(parts.parameters(_tree));
    _initializers(parts.initializers(_tree));
    _maybe('=', parts.target(_tree));
    print(parts.body(_tree));
  }

  void _initializers(Place list) {
    if (list != .none) _write(':');
    _all(list);
  }

  void _alias(Node node) {
    final parts = _tree.rightPlace(node), type = _tree.nodeAt(parts, 1);
    _write('typedef');
    final isOwn = _tree.start(type) == _tree.start(node);
    if (isOwn) print(_tree.leftNode(type));
    _nameOf(_tree.leftName(node));
    _types(_tree.placeAt(parts, 0));
    isOwn
        ? _parameters(_tree.placeAt(_tree.rightPlace(type), 1))
        : _maybe('=', type);
  }

  void _class(Node node, Kind kind) {
    final parts = ClassParts(_tree.rightPlace(node));
    final modifiers = parts.modifiers(_tree);
    _modifiers(modifiers);
    _write(switch (kind) {
      .classLike => 'class',
      .mixin => 'mixin',
      .extension => 'extension',
      .extensionType => 'extension type',
      _ => 'enum',
    });
    final primary = parts.primary(_tree);
    if (!primary.isNone) {
      final parts = ConstructorParts(_tree.rightPlace(primary));
      if (parts.modifiers(_tree).has(.isConst)) _write('const');
    }
    if (_tree.left(node) != 0) _nameOf(_tree.leftName(node));
    _types(parts.typeParameters(_tree));
    if (!primary.isNone) {
      if (_tree.source[_tree.start(primary)] == 0x2e) {
        _write('.');
        _nameOf(_tree.leftName(primary));
      }
      _parameters(
        ConstructorParts(_tree.rightPlace(primary)).parameters(_tree),
      );
    }
    final isApplication = modifiers.has(.application);
    _maybe(isApplication ? '=' : 'extends', parts.superclass(_tree));
    _behind('with', parts.mixins(_tree));
    _behind('on', parts.on(_tree));
    _behind('implements', parts.interfaces(_tree));
    _all(parts.constants(_tree));
    _all(parts.members(_tree));
  }

  void _behind(String word, Place list) {
    if (list != .none) _write(word);
    _all(list);
  }

  void _outer(Node node, Kind kind) {
    final left = _tree.leftNode(node), right = _tree.rightNode(node);
    switch (kind) {
      case .library:
        _write('library');
        if (_tree.left(node) != 0) _nameOf(_tree.leftName(node));
      case .import || .export:
        _write(kind.name);
        print(left);
        final parts = ImportParts(_tree.rightPlace(node));
        _all(parts.configurations(_tree));
        if (parts.modifiers(_tree).has(.deferred)) _write('deferred');
        if (parts.prefix(_tree) case final prefix when prefix != .none) {
          _write('as');
          _nameOf(prefix);
        }
        _all(parts.combinators(_tree));
      case .configuration:
        _write('if (');
        _nameOf(_tree.leftName(node));
        final parts = _tree.rightPlace(node);
        _maybe('==', _tree.nodeAt(parts, 0));
        _write(')');
        print(_tree.nodeAt(parts, 1));
      case .show || .hide:
        _write(kind.name);
        _names_(_tree.leftPlace(node));
      case .part:
        _maybe('part', left);
      case .partOf:
        _write('part of');
        print(left);
        if (_tree.right(node) != 0) _nameOf(_tree.rightName(node));
      case .unit:
        _all(_tree.leftPlace(node));
        _all(_tree.rightPlace(node));
      case .noBody:
        break;
      case .expressionBody:
        _maybe('=>', left);
      case .superInitializer || .thisInitializer:
        _write(kind == .superInitializer ? 'super' : 'this');
        if (_tree.leftName(node) != .unnamed) {
          _write('.');
          _nameOf(_tree.leftName(node));
        }
        _arguments(_tree.rightPlace(node));
      case .fieldInitializer:
        if (_tree.source[_tree.start(node) - 1] == 0x2e) _write('this .');
        _nameOf(_tree.leftName(node));
        _maybe('=', right);
      default:
        throw StateError('$kind');
    }
  }

  void _statement(Node node, Kind kind) => switch (kind) {
    .caseCondition => _case(node),
    .guarded => _guarded(node),
    .loopVariable => _marked('v', () => _loopVariable(node)),
    .switchMember => _switchMember(node),
    .catchClause => _catch(node),
    .asserting => _assertion(node),
    _ => _marked('s', () => _whole(node, kind)),
  };

  void _case(Node node) {
    print(_tree.leftNode(node));
    _maybe('case', _tree.rightNode(node));
  }

  void _guarded(Node node) {
    print(_tree.leftNode(node));
    _maybe('when', _tree.rightNode(node));
  }

  void _loopVariable(Node node) {
    final parts = _tree.leftPlace(node);
    _modifiers(_tree.modifiersAt(parts, 0));
    print(_tree.nodeAt(parts, 1));
    _nameOf(_tree.rightName(node));
  }

  void _switchMember(Node node) {
    _all(_tree.leftPlace(node), (head) {
      switch (_tree.kind(head)) {
        case .label:
          _nameOf(_tree.leftName(head));
        case .defaultHead:
          _write('default');
        default:
          _maybe('case', _tree.leftNode(head));
      }
      _write(':');
    });
    _all(_tree.rightPlace(node));
  }

  void _catch(Node node) {
    final parts = _tree.leftPlace(node);
    _maybe('on', _tree.nodeAt(parts, 0));
    if (!_tree.nodeAt(parts, 1).isNone) {
      _maybe('catch (', _tree.nodeAt(parts, 1));
      print(_tree.nodeAt(parts, 2));
      _write(')');
    }
    print(_tree.rightNode(node));
  }

  void _assertion(Node node) {
    _maybe('assert (', _tree.leftNode(node));
    print(_tree.rightNode(node));
    _write(')');
  }

  void _whole(Node node, Kind kind) {
    final left = _tree.leftNode(node), right = _tree.rightNode(node);
    switch (kind) {
      case .block:
        _in('{', _tree.leftPlace(node), '}');
      case .expressionStatement:
        print(left);
      case .empty:
        break;
      case .branch:
        final parts = _tree.rightPlace(node);
        _maybe('if (', left);
        _maybe(')', _tree.nodeAt(parts, 0));
        _maybe('else', _tree.nodeAt(parts, 1));
      case .whileLoop:
        _maybe('while (', left);
        _maybe(')', right);
      case .doLoop:
        _maybe('do', left);
        _maybe('while (', right);
        _write(')');
      case .forLoop:
        final parts = _tree.leftPlace(node);
        _write('for (');
        print(_tree.nodeAt(parts, 0));
        print(_tree.nodeAt(parts, 1));
        _all(_tree.placeAt(parts, 2));
        _maybe(')', right);
      case .forIn || .awaitForIn:
        final parts = _tree.leftPlace(node);
        _write(kind == .forIn ? 'for (' : 'await for (');
        print(_tree.nodeAt(parts, 0));
        _maybe('in', _tree.nodeAt(parts, 1));
        _maybe(')', right);
      case .switchStatement:
        _maybe('switch (', left);
        _in(') {', _tree.rightPlace(node), '}');
      case .labeled:
        _nameOf(_tree.leftName(node));
        _maybe(':', right);
      case .tryStatement:
        final parts = _tree.rightPlace(node);
        _maybe('try', left);
        _all(_tree.placeAt(parts, 1));
        _maybe('finally', _tree.nodeAt(parts, 0));
      default:
        _jump(node, kind, left);
    }
  }

  void _jump(Node node, Kind kind, Node left) {
    switch (kind) {
      case .returning:
        _write('return');
        print(left);
      case .breaking || .continuing:
        _write(kind == .breaking ? 'break' : 'continue');
        if (_tree.left(node) != 0) _nameOf(_tree.leftName(node));
      case .rethrowing:
        _write('rethrow');
      default:
        _maybe(kind == .yielding ? 'yield' : 'yield *', left);
    }
  }

  static const _relations = {
    Kind.equalPattern: '==', Kind.notEqualPattern: '!=', //
    Kind.lessPattern: '<', Kind.greaterPattern: '>',
    Kind.lessEqualPattern: '<=', Kind.greaterEqualPattern: '>=',
  };

  void _pattern(Node node, Kind kind) {
    if (kind == .restPattern) {
      _write('...');
      return print(_tree.leftNode(node));
    }
    if (kind == .entryPattern) {
      print(_tree.leftNode(node));
      return _maybe(':', _tree.rightNode(node));
    }
    if (kind == .fieldPattern) {
      if (_tree.source[_tree.start(node)] != 0x3a) {
        _nameOf(_tree.leftName(node));
      }
      return _maybe(':', _tree.rightNode(node));
    }
    if (kind == .declareFinal || kind == .declareVar) {
      void write() {
        _write(kind == .declareFinal ? 'final' : 'var');
        print(_tree.leftNode(node));
        _maybe('=', _tree.rightNode(node));
      }

      return _tree.right(node) == 0 ? write() : _marked('v', write);
    }
    _marked('p', () => _wholePattern(node, kind));
  }

  void _wholePattern(Node node, Kind kind) {
    final left = _tree.leftNode(node), right = _tree.rightNode(node);
    if (_relations[kind] case final operator?) return _maybe(operator, left);
    switch (kind) {
      case .orPattern || .andPattern:
        print(left);
        _maybe(kind == .orPattern ? '||' : '&&', right);
      case .castPattern:
        print(left);
        _maybe('as', right);
      case .nullCheckPattern || .nullAssertPattern:
        print(left);
        _write(kind == .nullCheckPattern ? '?' : '!');
      case .constantPattern:
        print(left);
      case .namePattern:
        _nameOf(_tree.leftName(node));
      case .variablePattern:
        final parts = _tree.rightPlace(node);
        _modifiers(_tree.modifiersAt(parts, 0));
        print(_tree.nodeAt(parts, 1));
        _nameOf(_tree.leftName(node));
      case .listPattern || .mapPattern:
        _types(_tree.leftPlace(node));
        final (open, close) = kind == .listPattern ? ('[', ']') : ('{', '}');
        _in(open, _tree.rightPlace(node), close);
      case .recordPattern:
        _in('(', _tree.leftPlace(node), ')');
      case .objectPattern:
        _unmarkedType(left);
        _in('(', _tree.rightPlace(node), ')');
      default:
        throw StateError('$kind');
    }
  }
}
