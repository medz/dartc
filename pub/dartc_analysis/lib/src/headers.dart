import 'dart:math';

import 'package:dartc_syntax/dartc_syntax.dart';

import 'algebra.dart';
import 'declarations.dart';
import 'defaults.dart';
import 'ids.dart';
import 'libraries.dart';
import 'rewriting.dart';
import 'scopes.dart';
import 'subtypes.dart';
import 'tables.dart';
import 'type_reader.dart';
import 'types.dart';
import 'variance.dart';

/// The type parameters and the supertypes of declarations, and what the
/// aliases stand for.
final class Headers(
  final Names _names,
  final Types _types,
  final Declarations _declarations,
  final Scopes _scopes,
  final Library _core,
) implements Hierarchy {
  this {
    for (final (name, type) in const [
      ('dynamic', TypeId.dynamicType),
      ('Never', TypeId.never),
    ]) {
      _aliased[_ofCore(name).index] = type.index;
    }
    _eachDeclaration(_addVariables);
    _eachDeclaration(_requireBounds);
    _eachDeclaration((id) {
      if (_declarations.kind(id) == .alias) _requireAlias(id);
      if (_declarations.kind(id) == .extension) _readExtended(id);
      if (_declarations.kind(id).isClass) _requireSupertypes(ClassId(id.index));
    });
  }

  DeclarationId _ofCore(String name) =>
      _scopes.find(_core.files.first, _names.add(name));
  ClassId _coreClass(String name) => ClassId(_ofCore(name).index);

  @override
  late final ClassId object = _coreClass('Object');
  @override
  late final ClassId future = _coreClass('Future');
  @override
  late final ClassId function = _coreClass('Function');
  @override
  late final ClassId record = _coreClass('Record');
  late final ClassId nullClass = _coreClass('Null');
  late final ClassId list = _coreClass('List');
  late final ClassId enumClass = _coreClass('Enum');
  late final ClassId futureOr = ClassId(
    _declarations
        .find(
          _declarations.ownerOf(future),
          _names.add('FutureOr').index << 2 | Slot.get.index,
        )
        .index,
  );

  late final algebra = Algebra(_types, this);

  /// The first type parameter of each declaration, and how many it has.
  final _firsts = Column();
  final _counts = Column();

  /// How far the bounds, the alias or the supertypes of each declaration are:
  /// 1 while they are being read, and 2 when they are known.
  final _bounded = Column();
  final _defaulted = Column();
  final _resolved = Column();

  final _lists = Lists();
  final _defaults = Column();

  /// What an alias stands for, and what an extension is on.
  final _aliased = Column();

  /// The types behind `extends`, `with`, and `implements` or `on`.
  final _superclasses = Column();
  final _mixins = Column();
  final _interfaces = Column();

  /// What [appliedTo] gives for the few classes where it is not [mixinsOf].
  final _applied = <ClassId, List<TypeId>>{};

  /// How many classes are between a class and `Object` at most.
  final _depths = Column();

  /// All classes that are above a class, and their types there.
  final _above = Column();
  final _typesAbove = PairTable();

  void _eachDeclaration(void Function(DeclarationId id) see) {
    for (var i = 1; i < _declarations.length; i++) {
      see(DeclarationId(i));
    }
  }

  // Type parameters.

  (VariableId, int) variablesOf(DeclarationId id) =>
      (VariableId(_firsts[id.index]), _counts[id.index]);

  bool has(DeclarationId id, VariableId variable) {
    final (first, count) = variablesOf(id);
    return variable.index >= first.index &&
        variable.index < first.index + count;
  }

  /// The type parameter [name] of a declaration.
  VariableId? variableOf(DeclarationId id, NameId name) {
    final (first, count) = variablesOf(id);
    for (var i = first.index; i < first.index + count; i++) {
      if (_types.nameOf(VariableId(i)) == name) return VariableId(i);
    }
    return null;
  }

  Place _typeParameters(DeclarationId id) {
    final node = _declarations.nodeOf(id);
    if (node.isNone) return .none;
    final tree = _declarations.fileOf(id).tree, parts = tree.rightPlace(node);
    return switch (_declarations.kind(id)) {
      .function => FunctionParts(parts).typeParameters(tree),
      .alias => tree.placeAt(parts, 0),
      final kind when kind.hasMembers => ClassParts(parts).typeParameters(tree),
      _ => .none,
    };
  }

  void _addVariables(DeclarationId id) {
    final list = _typeParameters(id);
    if (list == .none) return;
    final names = TypeReader.namesOf(_declarations.fileOf(id).tree, list);
    _firsts[id.index] = _types.addVariables(names).index;
    _counts[id.index] = names.length;
  }

  /// What reads the types inside of [id]. Those that are named are given to
  /// [see].
  TypeReader readerOf(
    DeclarationId id, {
    SourceFile? source,
    void Function(Node node, DeclarationId id, List<TypeId> arguments)? see,
  }) => TypeReader(
    _names,
    _types,
    _declarations,
    _scopes,
    this,
    id,
    source: source,
    see: see,
  );

  void _requireBounds(DeclarationId id) {
    if (_bounded[id.index] == 2 || _counts[id.index] == 0) return;
    if (_bounded[id.index] == 1) {
      _declarations.fail(id, 'bounds depend on themselves');
    }
    _bounded[id.index] = 1;
    final tree = _declarations.fileOf(id).tree;
    readBounds(readerOf(id), tree, _typeParameters(id), variablesOf(id).$1);
    _bounded[id.index] = 2;
  }

  /// Whether a bound is written for the type parameter [index] of [id].
  bool isBounded(DeclarationId id, int index) {
    final tree = _declarations.fileOf(id).tree;
    return !tree.rightNode(tree.itemNode(_typeParameters(id), index)).isNone;
  }

  /// Tells the bounds of the [typeParameters], which start with [first]. One
  /// without a bound has `Object?`.
  void readBounds(
    TypeReader reader,
    Tree tree,
    Place typeParameters,
    VariableId first,
  ) {
    for (var i = 0; i < tree.count(typeParameters); i++) {
      final bound = tree.rightNode(tree.itemNode(typeParameters, i));
      _types.setBound(
        VariableId(first.index + i),
        bound.isNone ? objectOrNull : expand(reader.readBound(bound)),
      );
    }
    for (var i = 0; i < tree.count(typeParameters); i++) {
      if (isBelowItself(VariableId(first.index + i), (type) => type)) {
        reader.failAt(tree.itemNode(typeParameters, i), belowItself);
      }
    }
  }

  /// Whether each bound of [id] is a type without the type parameters of [id].
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L8052-L8102)
  bool hasSimpleBounds(DeclarationId id) {
    _requireBounds(id);
    final (first, count) = variablesOf(id);
    for (var i = 0; i < count; i++) {
      if (!isBounded(id, i)) continue;
      final bound = _types.boundOf(VariableId(first.index + i));
      for (var j = 0; j < count; j++) {
        final other = VariableId(first.index + j);
        if (_types.varianceOf(other, bound) != .none) return false;
      }
    }
    return true;
  }

  static const belowItself = 'a type parameter cannot be its own bound';

  /// Whether [variable] has itself as its bound, by way of the bounds of
  /// others. [erased] tells what a bound stands for.
  bool isBelowItself(VariableId variable, TypeId Function(TypeId) erased) {
    final seen = {variable};
    for (var next = variable; ;) {
      final bound = erased(_types.boundOf(next));
      if (_types.kind(bound) != .variable) return false;
      next = _types.variableOf(bound);
      if (!seen.add(next)) return true;
    }
  }

  late final TypeId objectType = _types.interface(object);
  late final TypeId objectOrNull = _types.nullable(objectType);

  /// The type arguments that the declaration [id] has where they are left out.
  List<TypeId> defaultsOf(DeclarationId id) => [
    for (final type in writtenDefaultsOf(id)) expand(type),
  ];

  /// The same with the aliases that are in the bounds. They have to stay as
  /// what they stand for may have a type parameter in places that make no type
  /// that keeps to the bounds.
  List<TypeId> writtenDefaultsOf(DeclarationId id) {
    final (first, count) = variablesOf(id);
    if (count == 0) return const [];
    if (_defaulted[id.index] == 0) {
      final values = defaultArguments(
        _types,
        first,
        _writtenBoundsOf(id),
        variancesOf(id),
      );
      _defaults[id.index] = _lists.add(values as List<int>);
      _defaulted[id.index] = 1;
    }
    return _lists.all(_defaults[id.index]) as List<TypeId>;
  }

  List<TypeId> _writtenBoundsOf(DeclarationId id) {
    _requireBounds(id);
    final tree = _declarations.fileOf(id).tree, list = _typeParameters(id);
    final reader = readerOf(id);
    final bounds = [
      for (var i = 0; i < tree.count(list); i++)
        tree.rightNode(tree.itemNode(list, i)),
    ];
    return [
      for (final bound in bounds)
        bound.isNone ? TypeId.dynamicType : reader.readBound(bound),
    ];
  }

  /// How the type that [id] declares changes with its type parameters. One
  /// that is not in it counts as if the type was a class.
  List<Variance> variancesOf(DeclarationId id) {
    final (first, count) = variablesOf(id);
    final type = _declarations.kind(id) == .alias ? thisType(id) : TypeId.none;
    return [
      for (var i = 0; i < count; i++)
        switch (type == TypeId.none
            ? Variance.covariant
            : _types.varianceOf(VariableId(first.index + i), type)) {
          .none => .covariant,
          final own => own,
        },
    ];
  }

  // Types of declarations.

  TypeId typeWithDefaults(DeclarationId id) => typeOf(id, defaultsOf(id));

  /// The type that a class or an alias is with these type [arguments].
  TypeId typeOf(DeclarationId id, List<TypeId> arguments) {
    if (_declarations.kind(id) == .alias) {
      _requireAlias(id);
      final type = TypeId(_aliased[id.index]);
      return _types.substitute(type, variablesOf(id).$1, arguments);
    }
    if (id == nullClass) return TypeId.nullType;
    if (id == futureOr) return _types.futureOr(arguments.single);
    return _types.interface(ClassId(id.index), arguments);
  }

  /// The same, but an alias that has type arguments stays.
  TypeId writtenTypeOf(DeclarationId id, List<TypeId> arguments) =>
      arguments.isNotEmpty && _declarations.kind(id) == .alias
      ? _types.alias(id, arguments, variancesOf(id))
      : typeOf(id, arguments);

  /// [type] with what the aliases stand for in their places.
  TypeId expand(TypeId type) {
    if (!_types.hasAlias(type)) return type;
    if (_types.kind(type) != .alias) return _types.mapParts(type, expand);
    return typeOf(_types.aliasOf(type), [
      for (final argument in _types.aliasArguments(type)) expand(argument),
    ]);
  }

  /// What the alias [id] stands for with the [arguments], with the aliases that
  /// are in that.
  TypeId writtenBodyOf(DeclarationId id, List<TypeId> arguments) {
    final tree = _declarations.fileOf(id).tree;
    final type = tree.nodeAt(tree.rightPlace(_declarations.nodeOf(id)), 1);
    return _types.substitute(
      readerOf(id).readAsWritten(type),
      variablesOf(id).$1,
      arguments,
    );
  }

  /// The type of `this` in a class.
  TypeId thisType(DeclarationId id) => typeOf(id, thisArguments(id));

  /// The type parameters of a declaration as type arguments.
  List<TypeId> thisArguments(DeclarationId id) {
    final (first, count) = variablesOf(id);
    return [
      for (var i = 0; i < count; i++)
        _types.variable(VariableId(first.index + i)),
    ];
  }

  void _requireAlias(DeclarationId id) {
    if (_aliased[id.index] != 0) return;
    if (_resolved[id.index] == 1) {
      _declarations.fail(id, 'refers to itself');
    }
    _resolved[id.index] = 1;
    final tree = _declarations.fileOf(id).tree;
    final type = tree.nodeAt(tree.rightPlace(_declarations.nodeOf(id)), 1);
    _aliased[id.index] = readerOf(id).read(type).index;
  }

  // Supertypes.

  TypeId superclassOf(ClassId id) => TypeId(_superclasses[id.index]);

  /// Whether objects of the class [id] are in the memory of C, as they are
  /// structs or unions.
  bool isInMemoryOfC(ClassId id) =>
      const {'Struct', 'Union'}.contains(foreignName(superclassOf(id)));

  /// How `dart:ffi` calls the class of [type], if it is one of those.
  String? foreignName(TypeId type) {
    if (_types.kind(type) != .interface) return null;
    final id = _types.classOf(type);
    return '${_declarations.libraryOf(id).uri}' == 'dart:ffi'
        ? _names.text(_declarations.name(id))
        : null;
  }

  List<TypeId> mixinsOf(ClassId id) =>
      _lists.all(_mixins[id.index]) as List<TypeId>;

  /// The mixins whose members [id] has. A class that is no more than another
  /// name for `Object` with a mixin has the members of that, so it brings them
  /// where it is mixed in.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/class-modifiers/feature-specification.md#L842-L848)
  List<TypeId> appliedTo(ClassId id) => _applied[id] ?? mixinsOf(id);

  /// The types behind `implements`, and those behind `on` of a mixin.
  List<TypeId> interfacesOf(ClassId id) =>
      _lists.all(_interfaces[id.index]) as List<TypeId>;

  /// The types behind `on` of the mixin that [type] is.
  Iterable<TypeId> requiredBy(TypeId type) {
    final id = _types.classOf(type), tree = _declarations.fileOf(id).tree;
    final parts = ClassParts(tree.rightPlace(_declarations.nodeOf(id)));
    return interfacesOf(id)
        .take(tree.count(parts.on(tree)))
        .map((required) => _seenFrom(type, required));
  }

  @override
  int depthOf(ClassId id) => _depths[id.index];

  Iterable<TypeId> directlyAbove(ClassId id) => [
    if (superclassOf(id) != TypeId.none) superclassOf(id),
    ...mixinsOf(id),
    ...interfacesOf(id),
  ];

  /// The type that an extension is on.
  TypeId extendedBy(DeclarationId extension) =>
      TypeId(_aliased[extension.index]);

  void _readExtended(DeclarationId id) {
    final tree = _declarations.fileOf(id).tree;
    final parts = ClassParts(tree.rightPlace(_declarations.nodeOf(id)));
    final type = readerOf(id).read(tree.itemNode(parts.on(tree), 0));
    _aliased[id.index] = type.index;
  }

  /// The types of all classes above [id], in its own type parameters.
  @override
  List<TypeId> supertypesOf(ClassId id) =>
      _lists.all(_above[id.index]) as List<TypeId>;

  void _requireSupertypes(ClassId id) {
    if (_resolved[id.index] == 2) return;
    if (_resolved[id.index] == 1) {
      _declarations.fail(id, 'a type cannot be its own supertype');
    }
    _resolved[id.index] = 1;
    final tree = _declarations.fileOf(id).tree, reader = readerOf(id);
    final node = _declarations.nodeOf(id);
    final parts = ClassParts(tree.rightPlace(node));
    final above = <TypeId>[];
    List<TypeId> read(Place list, {bool areMixins = false}) => [
      for (var i = 0; i < tree.count(list); i++)
        _readAbove(
          id,
          above,
          reader,
          tree,
          tree.itemNode(list, i),
          isMixin: areMixins,
        ),
    ];

    final superclass = parts.superclass(tree);
    if (!superclass.isNone) {
      final type = _readAbove(id, above, reader, tree, superclass);
      _superclasses[id.index] = type.index;
    } else if (id != object && _declarations.kind(id) != .extensionType) {
      _superclasses[id.index] = objectType.index;
      _addAbove(id, above, objectType);
    }
    _mixins[id.index] = _lists.add(
      read(parts.mixins(tree), areMixins: true) as List<int>,
    );
    _apply(id);
    _interfaces[id.index] = _lists.add([
      ...read(parts.on(tree)) as List<int>,
      ...read(parts.interfaces(tree)) as List<int>,
      if (_declarations.kind(id) == .enumeration)
        _addAbove(id, above, _types.interface(enumClass)).index,
    ]);
    _above[id.index] = _lists.add(above as List<int>);
    _depths[id.index] = _depthBelow(id);
    _resolved[id.index] = 2;
  }

  /// Finds what [appliedTo] gives for [id].
  void _apply(ClassId id) {
    final mixins = mixinsOf(id);
    bool isName(TypeId type) =>
        _declarations.modifiers(_types.classOf(type)).has(.application);
    if (!mixins.any(isName)) return;
    _applied[id] = [
      for (final type in mixins) ...[
        for (final inner in appliedTo(_types.classOf(type)))
          _seenFrom(type, inner),
        type,
      ],
    ];
  }

  TypeId _readAbove(
    ClassId id,
    List<TypeId> above,
    TypeReader reader,
    Tree tree,
    Node node, {
    bool isMixin = false,
  }) {
    var type = reader.read(node);
    if (_types.kind(type) != .interface) {
      _declarations.fileOf(id).failAt(node, 'expected a class');
    }
    final mixin = _types.classOf(type);
    _requireSupertypes(mixin);
    final hasArguments = _types.count(type) == 0 || tree.right(node) != 0;
    if (isMixin && !hasArguments) type = _inferred(id, mixin) ?? type;
    return _addAbove(id, above, type);
  }

  /// The type of a [mixin] whose type arguments are left out, from the types
  /// above [id] that it is on.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/archive/feature-specifications/mixin-inference.md)
  TypeId? _inferred(ClassId id, ClassId mixin) {
    if (_declarations.kind(mixin) != .mixin) return null;
    final (first, count) = variablesOf(mixin);
    final arguments = List.filled(count, TypeId.none);
    for (final wanted in requiredBy(thisType(mixin))) {
      final actual = _typesAbove.of(id.index, _types.classOf(wanted).index);
      if (actual != 0) {
        matchArguments(_types, wanted, TypeId(actual), first, arguments);
      }
    }
    if (!arguments.contains(TypeId.none)) {
      return _types.interface(mixin, arguments);
    }
    final known = [
      for (final (i, own) in arguments.indexed)
        own == TypeId.none ? _types.variable(VariableId(first.index + i)) : own,
    ];
    final bounds = [
      for (final (i, bound) in _writtenBoundsOf(mixin).indexed)
        arguments[i] == TypeId.none
            ? _types.substitute(bound, first, known)
            : arguments[i],
    ];
    final all = defaultArguments(_types, first, bounds, variancesOf(mixin));
    return _types.interface(mixin, all.map(expand).toList());
  }

  /// The number of steps on the longest way from [id] to `Object`. Each mixin
  /// that a superclass has makes one class more.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L23340-L23343)
  int _depthBelow(ClassId id) {
    int depth(TypeId type) => _depths[_types.classOf(type).index];
    final superclass = superclassOf(id), mixins = mixinsOf(id);
    var below = superclass == TypeId.none ? -1 : depth(superclass);
    for (final mixin in mixins) {
      below = max(below, depth(mixin)) + 1;
    }
    final isApplication = _declarations.modifiers(id).has(.application);
    var result = isApplication ? below : below + 1;
    for (final type in interfacesOf(id)) {
      result = max(result, depth(type) + 1);
    }
    return result;
  }

  /// Adds [type] and all above it to the types above [id].
  TypeId _addAbove(ClassId id, List<TypeId> above, TypeId type) {
    final direct = _types.classOf(type);
    _requireSupertypes(direct);
    _enterAbove(id, above, type);
    for (final next in supertypesOf(direct)) {
      _enterAbove(id, above, _seenFrom(type, next));
    }
    return type;
  }

  void _enterAbove(ClassId id, List<TypeId> above, TypeId type) {
    final superclass = _types.classOf(type).index;
    final other = _typesAbove.of(id.index, superclass);
    if (other == 0) {
      _typesAbove.set(id.index, superclass, type.index);
      above.add(type);
    } else if (other != type.index) {
      final merged = algebra.canonical.merge(
        algebra.canonical.normalize(TypeId(other)),
        algebra.canonical.normalize(type),
      );
      if (merged == TypeId.none) {
        _declarations.fail(id, 'implements one class with two different types');
      }
      _typesAbove.set(id.index, superclass, merged.index);
      above[above.indexOf(TypeId(other))] = merged;
    }
  }

  /// A type in the type parameters of the class of [type], with the type
  /// arguments that these have there.
  TypeId _seenFrom(TypeId type, TypeId inside) => _types.isOpen(inside)
      ? _types.substitute(
          inside,
          variablesOf(_types.classOf(type)).$1,
          _types.arguments(type),
        )
      : inside;

  @override
  TypeId supertypeOf(TypeId type, ClassId superclass) {
    if (_types.classOf(type) == superclass) return type;
    final above = TypeId(
      _typesAbove.of(_types.classOf(type).index, superclass.index),
    );
    return above == .none ? above : _seenFrom(type, above);
  }

  @override
  bool isObject(TypeId type) =>
      _types.classOf(type) == object ||
      _typesAbove.of(_types.classOf(type).index, object.index) != 0;
}
