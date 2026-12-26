import 'package:dartc_syntax/dartc_syntax.dart';

part 'statement_printer.dart';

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
      (write ?? add)(_tree.itemNode(list, i));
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
    add(node);
  }

  void add(Node node) {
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
      add(_tree.leftNode(node));
      _arguments(_tree.rightPlace(node));
    } else {
      add(node);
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
        add(left);
        _write(operator);
        add(right);
      });
    }
    if (_prefix[kind] case final operator?) {
      return _marked('e', () {
        _write(operator);
        add(left);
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
              : add(_tree.itemNode(parts, i));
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
        add(left);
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
        add(left);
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
        add(left);
        if (_tree.kind(left) != .cascadeTarget) {
          _write(kind == .property ? '.' : '?.');
        }
        _nameOf(_tree.rightName(node));
      case .element || .nullElement:
        add(left);
        if (kind == .nullElement) _write('?');
        _maybe('[', right);
        _write(']');
      case .call:
        add(left);
        _arguments(_tree.rightPlace(node));
      case .instantiate:
        add(left);
        _types(_tree.rightPlace(node));
      case .notNull:
        add(left);
        _write('!');
      case .incrementAfter || .decrementAfter:
        _marked('e', () {
          add(left);
          _write(kind == .incrementAfter ? '++' : '--');
        });
      case .conditional:
        final parts = _tree.rightPlace(node);
        _marked('e', () {
          add(left);
          _maybe('?', _tree.nodeAt(parts, 0));
          _maybe(':', _tree.nodeAt(parts, 1));
        });
      case .cascade || .nullCascade:
        _marked('e', () {
          add(left);
          final sections = _tree.rightPlace(node);
          for (var i = 0; i < _tree.count(sections); i++) {
            _dots = i == 0 && kind == .nullCascade ? '?..' : '..';
            add(_tree.itemNode(sections, i));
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
        add(left);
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
        add(_tree.leftNode(node));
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
      add(node);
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
          add(_tree.nodeAt(parts, 1));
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
          add(right);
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
    add(function.isNone ? type : _tree.leftNode(function));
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
    add(parts.result(_tree));
    if (modifiers.has(.getter)) _write('get');
    if (modifiers.has(.setter)) _write('set');
    if (modifiers.has(.operator)) _write('operator');
    final name = _tree.leftName(node);
    if (name != .none) _write(name == .negate ? '-' : _names.text(name));
    _types(parts.typeParameters(_tree));
    if (!modifiers.has(.getter)) _parameters(parts.parameters(_tree));
    _async(modifiers);
    add(parts.body(_tree));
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
    add(parts.body(_tree));
  }

  void _initializers(Place list) {
    if (list != .none) _write(':');
    _all(list);
  }

  void _alias(Node node) {
    final parts = _tree.rightPlace(node), type = _tree.nodeAt(parts, 1);
    _write('typedef');
    final isOwn = _tree.start(type) == _tree.start(node);
    if (isOwn) add(_tree.leftNode(type));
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
        add(left);
        final parts = ImportParts(_tree.rightPlace(node));
        _all(parts.configurations(_tree));
        if (parts.modifiers(_tree).has(.deferred)) _write('deferred');
        if (parts.prefix(_tree) case final prefix when prefix != .none) {
          _write('as');
          _nameOf(prefix);
        }
        _all(parts.combinators(_tree));
      case .packagePath:
        _write(
          .fromCharCodes(_tree.source, _tree.start(node), _tree.left(node)),
        );
      case .configuration:
        _write('if (');
        _nameOf(_tree.leftName(node));
        final parts = _tree.rightPlace(node);
        _maybe('==', _tree.nodeAt(parts, 0));
        _write(')');
        add(_tree.nodeAt(parts, 1));
      case .show || .hide:
        _write(kind.name);
        _names_(_tree.leftPlace(node));
      case .part:
        _maybe('part', left);
      case .partOf:
        _write('part of');
        add(left);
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
}
