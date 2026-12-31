import 'package:dartc_syntax/dartc_syntax.dart';

import 'declarations.dart';
import 'headers.dart';
import 'ids.dart';
import 'libraries.dart';
import 'rewriting.dart';
import 'scopes.dart';
import 'types.dart';

/// Tells which types the type annotations inside of a declaration mean.
final class TypeReader(
  final Names _names,
  final Types _types,
  final Declarations _declarations,
  final Scopes _scopes,
  final Headers _headers,
  final DeclarationId _owner, {

  /// Where the types are, if that is not where the declaration is.
  final SourceFile? _source,

  /// Looks at each type of a class or an alias that is named, with its type
  /// arguments.
  final void Function(Node node, DeclarationId id, List<TypeId> arguments)?
  _see,
}) {
  late final SourceFile _file = _source ?? _declarations.fileOf(_owner);
  Tree get _tree => _file.tree;

  /// The type parameters of what is inside of the declaration, the innermost
  /// at the end.
  final _inner = <VariableId>[];

  /// Whether aliases with type arguments stay in what is read.
  bool _keepsAliases = false;

  TypeId read(Node node) =>
      _keepsAliases ? _read(node) : _headers.expand(readAsWritten(node));

  /// The type with the aliases in it that [node] has.
  TypeId readAsWritten(Node node) {
    final around = _keepsAliases;
    _keepsAliases = true;
    final type = _read(node);
    _keepsAliases = around;
    return type;
  }

  TypeId _read(Node node) {
    switch (_tree.kind(node)) {
      case .voidType:
        return TypeId.voidType;
      case .nullableType:
        return _types.nullable(read(_tree.leftNode(node)));
      case .functionType:
        return _function(node);
      case .recordType:
        return _record(_tree.leftPlace(node));
      case .namedType:
        return _named(node);
      case .prefixedType:
        final names = _tree.leftPlace(node);
        final prefix = NameId(_tree.field(names, 0));
        final name = NameId(_tree.field(names, 1));
        _variable(prefix, node);
        if ((_scopes.prefixIn(_file, prefix)?.defers(prefix) ?? false)) {
          _file.failAt(
            node,
            'a type of a deferred library is not allowed here',
          );
        }
        return _declared(
          node,
          _scopes.findIn(_file, prefix, name, at: (_file, node)),
          name,
        );
      default:
        _file.failAt(node, 'expected a type');
    }
  }

  /// Whether a bound of a type parameter is read, where a type can not leave
  /// out type arguments that depend on each other.
  bool _isInBound = false;

  TypeId readBound(Node node) {
    final around = _isInBound;
    _isInBound = true;
    final type = readAsWritten(node);
    _isInBound = around;
    refuseGeneric(node, [type]);
    return type;
  }

  /// Fails if one of [types], which are bounds or type arguments, is a function
  /// with type parameters, and the library is from before that was allowed.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.14/small-features-21Q1/feature-specification.md#L64-L125)
  void refuseGeneric(Node node, List<TypeId> types) {
    if (_tree.version.hasGenericArguments) return;
    for (final type in types) {
      final own = _headers.expand(type);
      if (_types.kind(own) == .function &&
          _types.shapeOf(own).variableCount > 0) {
        _file.failAt(node, 'needs language version 2.14');
      }
    }
  }

  TypeId _named(Node node) {
    final name = _tree.leftName(node), variable = _variable(name, node);
    if (variable == null) {
      return _declared(
        node,
        _scopes.find(_file, name, at: (_file, node)),
        name,
      );
    }
    if (isOutside(variable)) _file.failAt(node, noInstance);
    if (_tree.right(node) != 0) {
      _file.failAt(node, 'a type parameter cannot have type arguments');
    }
    return _types.variable(variable);
  }

  /// The type parameter [name], if it is one at [node]. A member of a class
  /// around it hides types and prefixes.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L21242-L21252)
  VariableId? _variable(NameId name, Node node) {
    if (name == .wildcard) return null;
    if (innerVariable(name) case final inner?) return inner;
    for (
      var owner = _owner;
      owner != .none;
      owner = _declarations.ownerOf(owner)
    ) {
      if (owner != _owner && _declarations.kind(owner).hasMembers) {
        final key = _declarations.keyOf(name, _file.library, .get);
        if (_declarations.find(owner, key) != .none) {
          _file.failAt(node, "'${_names.text(name)}' is not a type");
        }
      }
      if (_headers.variableOf(owner, name) case final variable?) {
        return variable;
      }
    }
    return null;
  }

  static const noInstance =
      'type parameter is not available in a static context';

  /// Whether [variable] is one of the class around the declaration, which is
  /// static.
  bool isOutside(VariableId variable) {
    var owner = _owner;
    while (!_declarations.kind(owner).hasMembers) {
      if (owner == .none) return false;
      if (_headers.has(owner, variable)) return false;
      if (_declarations.isStatic(owner)) {
        return _headers.has(_declarations.ownerOf(owner), variable);
      }
      owner = _declarations.ownerOf(owner);
    }
    return false;
  }

  Never failAt(Node node, String message) => _file.failAt(node, message);

  /// The type parameter [name] of a function that is being read.
  VariableId? innerVariable(NameId name) {
    if (name == .wildcard) return null;
    for (var i = _inner.length - 1; i >= 0; i--) {
      if (_types.nameOf(_inner[i]) == name) return _inner[i];
    }
    return null;
  }

  /// What looks at the types in bounds, until these are all read.
  List<void Function()>? _waiting;

  /// Makes the type parameters known that a function in a body has, until
  /// [leave] is called.
  VariableId enter(Place typeParameters) {
    final names = namesOf(_tree, typeParameters);
    final first = _types.addVariables(names);
    for (var i = 0; i < names.length; i++) {
      _inner.add(VariableId(first.index + i));
    }
    // A bound can only be compared with once all of them are known.
    final around = _waiting, waiting = _waiting = <void Function()>[];
    _headers.readBounds(this, _tree, typeParameters, first);
    _waiting = around;
    for (final see in waiting) {
      around == null ? see() : around.add(see);
    }
    return first;
  }

  void leave(int count) => _inner.length -= count;

  TypeId _declared(Node node, DeclarationId id, NameId name) {
    final isType =
        _declarations.kind(id).isClass || _declarations.kind(id) == .alias;
    if (!isType) {
      final text = _names.text(name);
      _file.failAt(
        node,
        id == .none ? "no type '$text' here" : "'$text' is not a type",
      );
    }
    final list = _tree.rightPlace(node);
    final (_, count) = _headers.variablesOf(id);
    if (list != .none && _tree.count(list) != count) {
      _file.failAt(node, 'expected $count type arguments');
    }
    if (list == .none && count > 0 && _isInBound) {
      if (!_headers.hasSimpleBounds(id)) {
        _file.failAt(node, 'type arguments are required here');
      }
    }
    final arguments = list == .none
        ? _headers.writtenDefaultsOf(id)
        : readAll(list);
    refuseGeneric(node, arguments);
    if (_see case final see?) {
      final waiting = _waiting;
      waiting == null
          ? see(node, id, arguments)
          : waiting.add(() => see(node, id, arguments));
    }
    return _headers.writtenTypeOf(id, arguments);
  }

  List<TypeId> readAll(Place list) => [
    for (var i = 0; i < _tree.count(list); i++) read(_tree.itemNode(list, i)),
  ];

  TypeId _function(Node node) {
    final parts = _tree.rightPlace(node), result = _tree.leftNode(node);
    return functionOf(_tree.placeAt(parts, 0), (_) {
      final parameters = readParameters(_tree.placeAt(parts, 1));
      return _types.function(
        result.isNone ? TypeId.dynamicType : read(result),
        positional: parameters.positional,
        required: parameters.required,
        named: parameters.named,
      );
    });
  }

  /// The type of what has [typeParameters]. While [read] makes the type of the
  /// function inside, they are known.
  TypeId functionOf(
    Place typeParameters,
    TypeId Function(VariableId? first) read,
  ) {
    final count = _tree.count(typeParameters);
    if (count == 0) return read(null);
    final first = enter(typeParameters);
    final type = _types.generalize(read(first), first, count);
    leave(count);
    return type;
  }

  static List<NameId> namesOf(Tree tree, Place typeParameters) => [
    for (var i = 0; i < tree.count(typeParameters); i++)
      tree.leftName(tree.itemNode(typeParameters, i)),
  ];

  /// The types of the parameters in [list]. One without a type has what
  /// [typeOf] returns, or `dynamic`.
  ({List<TypeId> positional, int required, List<NamedType> named})
  readParameters(Place list, [TypeId? Function(int index, Node node)? typeOf]) {
    final positional = <TypeId>[], named = <NamedType>[];
    var required = 0;
    for (var i = 0; i < _tree.count(list); i++) {
      final node = _tree.itemNode(list, i);
      final parts = ParameterParts(_tree.rightPlace(node));
      final modifiers = parts.modifiers(_tree), annotation = parts.type(_tree);
      final type = annotation.isNone
          ? typeOf?.call(i, node) ?? TypeId.dynamicType
          : read(annotation);
      if (modifiers.has(.named)) {
        named.add(
          NamedType(
            argumentName(_tree.leftName(node), modifiers),
            type,
            isRequired: modifiers.has(.isRequired),
          ),
        );
      } else {
        positional.add(type);
        if (!modifiers.has(.optional)) required++;
      }
    }
    return (positional: positional, required: required, named: named);
  }

  /// What callers call the named parameter [name]. One that sets a private
  /// field has its name without the underscore.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.12/private-named-parameters/feature-specification.md#L276-L320)
  NameId argumentName(NameId name, Modifiers modifiers) {
    final sets = modifiers.has(Modifiers.isThis | .isFinal | .isVar);
    return sets && _names.isPrivate(name)
        ? _names.add(_names.text(name).substring(1))
        : name;
  }

  TypeId _record(Place list) {
    final fields = readParameters(list);
    return _types.record(fields.positional, fields.named);
  }
}
