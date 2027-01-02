import 'package:dartc_syntax/dartc_syntax.dart';

import 'declarations.dart';
import 'headers.dart';
import 'ids.dart';
import 'libraries.dart';
import 'rewriting.dart';
import 'tables.dart';
import 'types.dart';

/// Tells the type of the variable [id] by its initializer, for a parameter in
/// the header of a class by its default value, and for a value of an enum by
/// its arguments.
typedef InitialType = TypeId Function(DeclarationId id);

/// The members of classes and their types.
final class Members(
  final Names _names,
  final Types _types,
  final Declarations _declarations,
  final Headers _headers, {
  required final InitialType _initialType,
}) {
  /// The types of declarations, with 1 added, and which are being looked for.
  final _typed = Column();
  static const _inWork = 1;

  /// The members of instances that were looked up in the types above, with 1
  /// added, by class and key. Those with one type above have none unless they
  /// are far from `Object`, as they are found in a step or two.
  final _found = PairTable();

  // Lookup.

  /// The member of the instances of [type] that [key] means in its interface,
  /// or in one above.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L5512-L5679)
  DeclarationId find(ClassId type, int key) {
    final own = _declarations.find(type, key);
    if (own != .none && !_declarations.isStatic(own)) return own;
    final isShort =
        _headers.depthOf(type) & 7 != 0 &&
        _headers.directlyAbove(type).length < 2;
    final known = isShort ? 0 : _found.of(type.index, key);
    if (known != 0) return DeclarationId(known - 1);
    var found = findAbove(type, key);
    if (hides(type, key, found)) found = .none;
    if (!isShort) _found.set(type.index, key, found.index + 1);
    return found;
  }

  /// Whether a method in an extension type stands in front of the setter [above]
  /// that has the same name, or a setter in front of a method.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.3/extension-types/feature-specification.md#L535-L545)
  bool hides(ClassId type, int key, DeclarationId above) {
    if (above == .none || _declarations.kind(type) != .extensionType) {
      return false;
    }
    final isSetter = key & 3 == Slot.set.index;
    final other = _declarations.find(
      type,
      key ^ Slot.get.index ^ Slot.set.index,
    );
    return other != .none &&
        !_declarations.isStatic(other) &&
        _declarations.isMethod(isSetter ? other : above);
  }

  /// Fails at the member of [key] in [type] if it has one of its own.
  Never _failFor(ClassId type, int key, String message) {
    final own = _declarations.find(type, key);
    _declarations.fail(own == .none ? type : own, message);
  }

  /// The member of the types directly above [type] that has the best type. If
  /// others have one that is as good, [typeAbove] tells what they are together.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/feature-specification.md#L931-L951)
  DeclarationId findAbove(ClassId type, int key) {
    final found = <(DeclarationId, TypeId)>[];
    var isOne = true;
    for (final above in _headers.directlyAbove(type)) {
      final superclass = _types.classOf(above), id = find(superclass, key);
      if (id == .none) continue;
      found.add((id, above));
      isOne =
          isOne &&
          id == found.first.$1 &&
          _merged.of(superclass.index, key) == 0;
    }
    if (found.isEmpty) return .none;
    if (isOne) return found.first.$1;
    final isMethod = _declarations.isMethod(found.first.$1);
    if (found.any((other) => _declarations.isMethod(other.$1) != isMethod)) {
      final name = _names.text(_declarations.name(found.first.$1));
      _failFor(type, key, "'$name' is a method and a getter in the supertypes");
    }
    final subtypes = _headers.algebra.subtypes;
    final canonical = _headers.algebra.canonical;
    final isSet = key & 3 == Slot.set.index;
    final types = [for (final (id, above) in found) typeFound(above, key, id)];
    var first = DeclarationId.none, best = TypeId.none;
    for (final (index, own) in types.indexed) {
      final isBest = types.every(
        (other) => isSet
            ? subtypes.isSubtype(other, own)
            : subtypes.isSubtype(own, other),
      );
      if (!isBest) continue;
      if (first == .none) {
        first = found[index].$1;
        best = own;
      } else if (own != best) {
        final merged = canonical.merge(best, own);
        if (merged != TypeId.none) best = merged;
      }
    }
    if (first == .none) {
      final name = _names.text(_declarations.name(found.first.$1));
      _failFor(type, key, "supertypes disagree about '$name'");
    }
    if (best != typeIn(_headers.thisType(type), first)) {
      _merged.set(type.index, key, best.index);
    }
    return first;
  }

  /// What `super` has as the member of [key] in the class [type], and its type
  /// there: the one that runs, so that its values have that type. A mixin has
  /// what the types behind `on` have.
  (DeclarationId, TypeId) findSuper(ClassId type, int key) {
    final self = _headers.thisType(type);
    if (_declarations.kind(type) != .mixin) {
      final id = _findBelow(type, key);
      if (id != .none) return (id, typeIn(self, id));
    }
    final id = findAbove(type, key);
    return id == .none ? (id, .none) : (id, typeAbove(self, key, id));
  }

  /// The member of [key] that runs for an instance of the class [type].
  DeclarationId findImplementation(ClassId type, int key) {
    final id = findRunning(type, key);
    return id != .none ? id : _findBelow(type, key);
  }

  /// The member of [key] that runs in the superclass of [type] with its mixins.
  DeclarationId _findBelow(ClassId type, int key) {
    for (
      var next = type;
      next != .none;
      next = _types.classOf(_headers.superclassOf(next))
    ) {
      if (next != type) {
        final id = findRunning(next, key);
        if (id != .none) return id;
      }
      for (final mixin in _headers.appliedTo(next).reversed) {
        final id = findRunning(_types.classOf(mixin), key);
        if (id != .none) return id;
      }
      if (_headers.superclassOf(next) == .none) break;
    }
    return .none;
  }

  /// The member of [key] that [type] itself has a body for.
  DeclarationId findRunning(ClassId type, int key) {
    final id = _declarations.find(type, key);
    final runs =
        id != .none &&
        !_declarations.isStatic(id) &&
        !_declarations.isAbstract(id);
    return runs ? id : .none;
  }

  /// The types of members from above that are those of more than one, by class
  /// and key.
  final _merged = PairTable();

  /// The type of the member that [find] has found for a value of [type].
  TypeId typeFound(TypeId type, int key, DeclarationId member) {
    final owner = _types.classOf(type);
    return _declarations.ownerOf(member) == owner
        ? typeIn(type, member)
        : typeAbove(type, key, member);
  }

  /// The type of the member that [findAbove] has found for a value of [type].
  TypeId typeAbove(TypeId type, int key, DeclarationId member) {
    final owner = _types.classOf(type);
    final merged = TypeId(_merged.of(owner.index, key));
    if (merged == TypeId.none) return typeIn(type, member);
    final (first, _) = _headers.variablesOf(owner);
    return _types.substitute(merged, first, _types.arguments(type));
  }

  /// The type of [member] as one of the instances of [type].
  TypeId typeIn(TypeId type, DeclarationId member) {
    final own = typeOf(member), owner = _declarations.ownerOf(member);
    if (!_types.isOpen(own)) return own;
    final (first, count) = _headers.variablesOf(owner);
    if (count == 0) return own;
    final above = _headers.supertypeOf(type, ClassId(owner.index));
    return _types.substitute(own, first, _types.arguments(above));
  }

  /// The type of what a value of the extension type [type] is.
  TypeId representationOf(TypeId type) {
    final id = _types.classOf(type);
    var field = DeclarationId(id.index + 1);
    while (_declarations.kind(field) != .variable) {
      field = DeclarationId(_declarations.endOf(field));
    }
    return typeIn(type, field);
  }

  /// The type that a value of [type] has when the program runs, without the
  /// extension types in it.
  TypeId erased(TypeId type) {
    switch (_types.kind(type)) {
      case .interface
          when _declarations.kind(_types.classOf(type)) == .extensionType:
        return erased(representationOf(type));
      case .bound:
        return type;
      default:
        return erasedInside(type);
    }
  }

  /// [type] with what each of its parts is when the program runs.
  TypeId erasedInside(TypeId type) => _types.mapParts(type, erased);

  /// The constructor [name] of a class, or none.
  DeclarationId constructorOf(ClassId type, NameId name, Library from) =>
      _declarations.find(type, _declarations.keyOf(name, from, .create));

  /// The declaration of the constructor [name] of a class, which is that of a
  /// class above if this one applies mixins, or none if there is no declaration.
  DeclarationId runConstructorOf(ClassId type, NameId name, Library from) {
    var owner = type;
    while (_declarations.modifiers(owner).has(.application)) {
      owner = _types.classOf(_headers.superclassOf(owner));
    }
    return constructorOf(owner, name, from);
  }

  /// The type of the constructor [name] of a class, also if the class has it
  /// without a declaration, or none.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L4082-L4102)
  TypeId constructorType(ClassId type, NameId name, Library from) {
    final id = constructorOf(type, name, from);
    if (id != .none) return typeOf(id);
    final self = _headers.thisType(type);
    if (_declarations.modifiers(type).has(.application)) {
      final superclass = _headers.superclassOf(type);
      final above = constructorType(_types.classOf(superclass), name, from);
      if (above == TypeId.none) return above;
      final shape = _types.shapeOf(
        _types.substitute(
          above,
          _headers.variablesOf(_types.classOf(superclass)).$1,
          _types.arguments(superclass),
        ),
      );
      return _types.withResult(shape, self);
    }
    if (name != .unnamed) return .none;
    return _implied[type] ??= _hasConstructor(type)
        ? TypeId.none
        : _types.function(self);
  }

  /// The type of the constructor that each class has without a declaration, or
  /// none if it declares one.
  final _implied = <ClassId, TypeId>{};

  bool _hasConstructor(ClassId type) {
    final isEnum = _declarations.kind(type) == .enumeration;
    return _declarations
        .inside(type)
        .any(
          (id) =>
              _declarations.kind(id) == .constructor &&
              !(isEnum && _declarations.modifiers(id).has(.factory)),
        );
  }

  /// Whether the declared constructor [id] can make constants.
  bool isConstant(DeclarationId id) =>
      _declarations.modifiers(id).has(.isConst) ||
      _declarations.kind(_declarations.ownerOf(id)) == .enumeration &&
          !_declarations.modifiers(id).has(.factory);

  /// Whether the constructor [name] of [type] can make constants, also if the
  /// class has it without a declaration.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L6128-L6147)
  bool isConst(ClassId type, NameId name, Library from) {
    final id = constructorOf(type, name, from);
    if (id != .none) return isConstant(id);
    final superclass = _headers.superclassOf(type);
    if (superclass == TypeId.none) return true;
    return _declarations.modifiers(type).has(.application) &&
        isConst(_types.classOf(superclass), name, from) &&
        !mixesFields(type);
  }

  /// Whether a mixin of the class [type] has fields.
  bool mixesFields(ClassId type) => _headers
      .appliedTo(type)
      .any((mixin) => _declarations.inside(_types.classOf(mixin)).any(isField));

  /// Whether an instance has a place for the variable [id].
  bool isField(DeclarationId id) =>
      _declarations.kind(id) == .variable &&
      !_declarations.isStatic(id) &&
      !_declarations.modifiers(id).has(Modifiers.abstract | .external);

  // Types.

  /// The type of a declaration: of a function what it is to be called, and of
  /// a variable, a getter or a setter that of its value. It has the type
  /// parameters of the class around.
  TypeId typeOf(DeclarationId id) {
    final known = _typed[id.index];
    if (known > _inWork) return TypeId(known - 1);
    if (known == _inWork) {
      _declarations.fail(id, 'type depends on itself');
    }
    _typed[id.index] = _inWork;
    var type = TypeId.none;
    try {
      return type = _typeOf(id);
    } finally {
      _typed[id.index] = type == TypeId.none ? 0 : type.index + 1;
    }
  }

  TypeId _typeOf(DeclarationId id) => switch (_declarations.kind(id)) {
    .function => _functionType(id),
    .constructor => _constructorType(id),
    .variable => _variableType(id),
    .constant => _constantType(id),
    .enumValues => _headers.typeOf(_headers.list, [
      _headers.typeWithDefaults(_declarations.ownerOf(id)),
    ]),
    _ => throw StateError('$id has no type.'),
  };

  TypeId _functionType(DeclarationId id) {
    final tree = _declarations.fileOf(id).tree;
    final parts = FunctionParts(tree.rightPlace(_declarations.nodeOf(id)));
    final modifiers = _declarations.modifiers(id), result = parts.result(tree);
    final reader = _headers.readerOf(id);
    if (modifiers.has(.getter)) {
      if (!result.isNone) return reader.read(result);
      return _accessedAbove(id, .get) ?? TypeId.dynamicType;
    }
    if (modifiers.has(.setter)) {
      final parameters = reader.readParameters(
        parts.parameters(tree),
        (_, _) => _accessedAbove(id, .set),
      );
      if (parameters.positional.length != 1 || parameters.required != 1) {
        _declarations.fail(id, 'a setter needs exactly 1 parameter');
      }
      return parameters.positional.single;
    }
    final above = _methodAbove(id);
    final parameters = reader.readParameters(
      parts.parameters(tree),
      (index, node) => _parameterAbove(above, tree, index, node),
    );
    final (first, count) = _headers.variablesOf(id);
    final type = _types.function(
      switch (above) {
        _ when !result.isNone => reader.read(result),
        _ when _declarations.name(id) == .indexSet => TypeId.voidType,
        null => TypeId.dynamicType,
        final above => above.result,
      },
      positional: parameters.positional,
      required: parameters.required,
      named: parameters.named,
    );
    return _types.generalize(type, first, count);
  }

  bool _isInherited(DeclarationId id) =>
      _declarations.kind(_declarations.ownerOf(id)).isClass &&
      _declarations.kind(_declarations.ownerOf(id)) != .extensionType &&
      !_declarations.isStatic(id);

  int _keyOf(DeclarationId id, Slot slot) => _declarations.keyOf(
    _declarations.name(id),
    _declarations.libraryOf(id),
    slot,
  );

  /// The type of the getter or the setter above [id] with the same name. If
  /// both are there, it is that of [slot].
  TypeId? _accessedAbove(DeclarationId id, Slot slot) {
    if (!_isInherited(id)) return null;
    final owner = ClassId(_declarations.ownerOf(id).index);
    for (final next
        in slot == .get
            ? const [Slot.get, Slot.set]
            : const [Slot.set, Slot.get]) {
      final key = _keyOf(id, next), above = findAbove(owner, key);
      if (above != .none) {
        return typeAbove(_headers.thisType(owner), key, above);
      }
    }
    return null;
  }

  /// The type of the method that [id] overrides, with the type parameters of
  /// that in the place of its own.
  FunctionShape? _methodAbove(DeclarationId id) {
    if (!_isInherited(id) || _isComplete(id)) return null;
    final owner = ClassId(_declarations.ownerOf(id).index);
    final key = _keyOf(id, .get), above = findAbove(owner, key);
    if (above == .none) return null;
    final type = typeAbove(_headers.thisType(owner), key, above);
    if (_types.kind(type) != .function) return null;
    final (_, count) = _headers.variablesOf(id);
    if (_types.shapeOf(type).variableCount != count) return null;
    return _types.shapeOf(_types.instantiate(type, _headers.thisArguments(id)));
  }

  /// Whether all types of a method are written.
  bool _isComplete(DeclarationId id) {
    final tree = _declarations.fileOf(id).tree;
    final parts = FunctionParts(tree.rightPlace(_declarations.nodeOf(id)));
    final list = parts.parameters(tree);
    if (parts.result(tree).isNone) return false;
    for (var i = 0; i < tree.count(list); i++) {
      final parameter = tree.rightPlace(tree.itemNode(list, i));
      if (ParameterParts(parameter).type(tree).isNone) return false;
    }
    return true;
  }

  TypeId? _parameterAbove(
    FunctionShape? above,
    Tree tree,
    int index,
    Node node,
  ) {
    if (above == null) return null;
    final modifiers = ParameterParts(tree.rightPlace(node)).modifiers(tree);
    if (!modifiers.has(.named)) {
      return index < above.positionalCount ? above.positional(index) : null;
    }
    final named = above.indexOf(tree.leftName(node));
    return named < 0 ? null : above.named(named).type;
  }

  TypeId _variableType(DeclarationId id) {
    final annotation = _declarations.typeOf(id);
    if (!annotation.isNone) return _headers.readerOf(id).read(annotation);
    final isFinal = _declarations.modifiers(id).has(.isFinal);
    return _accessedAbove(id, isFinal ? .get : .set) ?? _initialType(id);
  }

  TypeId _constantType(DeclarationId id) {
    final owner = _declarations.ownerOf(id);
    if (_headers.variablesOf(owner).$2 == 0) return _headers.thisType(owner);
    final tree = _declarations.fileOf(id).tree;
    final parts = tree.rightPlace(_declarations.nodeOf(id));
    final types = Arguments(tree.placeAt(parts, 1)).types(tree);
    if (types == .none) return _initialType(id);
    final reader = _headers.readerOf(id);
    return _headers.typeOf(owner, reader.readAll(types));
  }

  TypeId _constructorType(DeclarationId id) {
    final tree = _declarations.fileOf(id).tree;
    final parts = ConstructorParts(tree.rightPlace(_declarations.nodeOf(id)));
    final owner = ClassId(_declarations.ownerOf(id).index);
    FunctionShape? above;
    TypeId? typeOfParameter(int index, Node node) {
      final parameter = ParameterParts(tree.rightPlace(node));
      final modifiers = parameter.modifiers(tree), name = tree.leftName(node);
      if (modifiers.has(.isSuper)) {
        above ??= _superConstructor(owner, tree, parts);
        if (modifiers.has(.named)) {
          final index = above!.indexOf(name);
          if (index >= 0) return above!.named(index).type;
        } else {
          final position = _superPosition(tree, parts, index);
          if (position < above!.positionalCount) {
            return above!.positional(position);
          }
        }
        _declarations.fileOf(id).failAt(node, 'no such parameter');
      }
      final key = _declarations.keyOf(name, _declarations.libraryOf(id), .get);
      final field = _declarations.find(owner, key);
      final declares = modifiers.has(Modifiers.isThis | .isFinal | .isVar);
      final isPrimary = parts.modifiers(tree).has(.primary);
      if (!declares &&
          (!isPrimary || _declarations.kind(owner) != .extensionType)) {
        return null;
      }
      if (field == .none) {
        _declarations.fileOf(id).failAt(node, 'no such field');
      }
      return typeOf(field);
    }

    final parameters = _headers
        .readerOf(id)
        .readParameters(parts.parameters(tree), typeOfParameter);
    return _types.function(
      _headers.thisType(owner),
      positional: parameters.positional,
      required: parameters.required,
      named: parameters.named,
    );
  }

  /// How many positional parameters in front of the one at [index] are for the
  /// constructor above.
  static int _superPosition(Tree tree, ConstructorParts parts, int index) {
    final list = parts.parameters(tree);
    var count = 0;
    for (var i = 0; i < index; i++) {
      final parameter = tree.rightPlace(tree.itemNode(list, i));
      final modifiers = ParameterParts(parameter).modifiers(tree);
      if (modifiers.has(.isSuper) && !modifiers.has(.named)) count++;
    }
    return count;
  }

  /// The constructor above that a constructor of [type] calls, with the type
  /// arguments that its class has there.
  FunctionShape _superConstructor(
    ClassId type,
    Tree tree,
    ConstructorParts parts,
  ) {
    final isPrimary = parts.modifiers(tree).has(.primary);
    final around = ClassParts(tree.rightPlace(_declarations.nodeOf(type)));
    var name = NameId.unnamed, place = _declarations.nodeOf(type);
    for (final list in [
      parts.initializers(tree),
      if (isPrimary)
        for (final body in around.primaryBodies(tree)) tree.leftPlace(body),
    ]) {
      for (var i = 0; i < tree.count(list); i++) {
        final initializer = tree.itemNode(list, i);
        if (tree.kind(initializer) == .superInitializer &&
            tree.leftName(initializer) != .none) {
          name = tree.leftName(initializer);
          place = initializer;
        }
      }
    }
    final superclass = _headers.superclassOf(type);
    final constructor = constructorOf(
      _types.classOf(superclass),
      name,
      _declarations.libraryOf(type),
    );
    if (constructor == .none) {
      final text = _names.text(name);
      _declarations
          .fileOf(type)
          .failAt(place, "superclass has no constructor '$text'");
    }
    return _types.shapeOf(typeIn(superclass, constructor));
  }
}
