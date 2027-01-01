import 'dart:typed_data';

import 'package:dartc_syntax/dartc_syntax.dart';

import 'ids.dart';
import 'variance.dart';

enum TypeKind() {
  none,
  dynamicType,
  voidType,
  never,
  nullType,
  unknown,

  /// A class with its type arguments.
  interface,
  futureOr,

  /// Another type or null.
  nullable,
  function,
  record,

  /// A type parameter of a declaration.
  variable,

  /// A type parameter of a function type around, by how many of those that
  /// have some are between, and its index.
  bound,

  /// A type parameter that is known to have another type, too.
  promoted,

  /// An alias with its type arguments, as a program has it. Only what looks at
  /// bounds sees one. All others have what it stands for.
  alias;

  bool get isFixed => index <= unknown.index;
}

/// A parameter of a function type or a field of a record that has a name.
final class const NamedType(
  final NameId name,
  final TypeId type, {
  final bool isRequired = false,
}) {
  NamedType withType(TypeId type) =>
      NamedType(name, type, isRequired: isRequired);
}

/// The types of a program, each of them once, in columns. A function type
/// calls its own type parameters by their places, so two that differ in the
/// names of those are one type.
final class Types() {
  this {
    for (final kind in TypeKind.values.where((k) => k.isFixed)) {
      _intern(kind, 0, const []);
    }
  }

  Uint8List _kinds = Uint8List(1 << 10);
  Uint32List _heads = Uint32List(1 << 10);
  Uint32List _places = Uint32List(1 << 10);

  /// How many function types around a type names type parameters of, whether
  /// it names one of a declaration, and whether an alias is in it.
  Uint8List _looseness = Uint8List(1 << 10);
  int _length = 0;

  /// The count of the items of each type and then those.
  Uint32List _items = Uint32List(1 << 12);
  int _itemsLength = 0;
  Int32List _table = Int32List(1 << 11)..fillRange(0, 1 << 11, -1);

  /// The names and the bounds of the type parameters of declarations.
  final _names = <NameId>[];
  final _bounds = <TypeId>[];

  static const _hasVariable = 0x80;
  static const _hasUnknown = 0x40;
  static const _hasAlias = 0x20;

  int get length => _length;

  TypeKind kind(TypeId type) => TypeKind.values[_kinds[type.index]];

  /// Whether a type parameter of a declaration is in [type].
  bool isOpen(TypeId type) => _looseness[type.index] & _hasVariable != 0;

  /// How many function types have to be around [type], because it names their
  /// type parameters.
  int looseness(TypeId type) => _looseness[type.index] & 0x1f;

  /// Whether nothing of [type] is left open, as in the schema of a type.
  bool isKnown(TypeId type) => _looseness[type.index] & _hasUnknown == 0;

  bool hasAlias(TypeId type) => _looseness[type.index] & _hasAlias != 0;

  // Type parameters.

  /// Adds type parameters, whose bounds are still to be told, and returns the
  /// first of them.
  VariableId addVariables(List<NameId> names) {
    final first = _bounds.length;
    _names.addAll(names);
    _bounds.addAll(List.filled(names.length, TypeId.none));
    return VariableId(first);
  }

  NameId nameOf(VariableId variable) => _names[variable.index];

  TypeId boundOf(VariableId variable) {
    final bound = writtenBoundOf(variable);
    return kind(bound) == .nullable && kind(partOf(bound)) == .nullable
        ? partOf(bound)
        : bound;
  }

  /// The same, but `Object?` has one more `?` if the program has it as the
  /// bound. Without a bound, a type argument that nothing tells is `dynamic`.
  TypeId writtenBoundOf(VariableId variable) => _bounds[variable.index];
  TypeId twiceNullable(TypeId nullable) =>
      _intern(.nullable, nullable.index, const []);

  /// The bound of a type parameter without one, once a program has `Object`.
  TypeId unbounded = TypeId.none;

  void setBound(VariableId variable, TypeId bound) =>
      _bounds[variable.index] = bound;

  // Making types.

  TypeId interface(ClassId type, [List<TypeId> arguments = const []]) =>
      _intern(.interface, type.index, arguments as List<int>);

  /// The alias [id] with [arguments], with each of which it changes as the
  /// [variances] tell.
  TypeId alias(
    DeclarationId id,
    List<TypeId> arguments,
    List<Variance> variances,
  ) => _intern(.alias, id.index, [
    for (var i = 0; i < arguments.length; i++)
      arguments[i].index << 2 | variances[i].index,
  ]);

  TypeId futureOr(TypeId type) => _intern(.futureOr, type.index, const []);

  /// `Never?` has the values of `Null`, but a variable that starts with one can
  /// have another type.
  /// [Local variables](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/feature-specification.md#L775-L777)
  TypeId nullable(TypeId type) => switch (kind(type)) {
    .dynamicType || .voidType || .nullType || .nullable => type,
    .unknown => type,
    _ => _intern(.nullable, type.index, const []),
  };

  TypeId variable(VariableId variable) =>
      _intern(.variable, variable.index, const []);

  TypeId bound(int depth, int index) =>
      _intern(.bound, depth << 16 | index, const []);

  TypeId promoted(VariableId variable, TypeId type) =>
      _intern(.promoted, variable.index, [type.index]);

  /// The type of functions. The [bounds] are those of its type parameters,
  /// which all of its parts name by [bound].
  TypeId function(
    TypeId result, {
    List<TypeId> bounds = const [],
    List<TypeId> positional = const [],
    int? required,
    List<NamedType> named = const [],
  }) => _intern(.function, bounds.length, [
    result.index,
    required ?? positional.length,
    positional.length,
    for (final bound in bounds) bound.index,
    for (final type in positional) type.index,
    for (final parameter in _inOrder(named)) ...[
      parameter.name.index,
      parameter.type.index << 1 | (parameter.isRequired ? 1 : 0),
    ],
  ]);

  TypeId record(List<TypeId> positional, [List<NamedType> named = const []]) =>
      _intern(.record, positional.length, [
        for (final type in positional) type.index,
        for (final field in _inOrder(named)) ...[
          field.name.index,
          field.type.index,
        ],
      ]);

  static List<NamedType> _inOrder(List<NamedType> named) => named.length < 2
      ? named
      : ([...named]..sort((a, b) => a.name.index - b.name.index));

  // Taking types apart.

  ClassId classOf(TypeId type) => ClassId(_heads[type.index]);
  VariableId variableOf(TypeId type) => VariableId(_heads[type.index]);
  int depthOf(TypeId bound) => _heads[bound.index] >> 16;
  int indexOf(TypeId bound) => _heads[bound.index] & 0xffff;

  /// What the type of a nullable one or of a `FutureOr` is made of.
  TypeId partOf(TypeId type) => TypeId(_heads[type.index]);

  /// The type that a promoted type parameter is known to have.
  TypeId promotionOf(TypeId type) => TypeId(item(type, 0));

  int count(TypeId type) => _items[_places[type.index]];
  int item(TypeId type, int index) => _items[_places[type.index] + 1 + index];
  TypeId typeAt(TypeId type, int index) => TypeId(item(type, index));

  List<TypeId> arguments(TypeId type) => [
    for (var i = 0; i < count(type); i++) typeAt(type, i),
  ];

  DeclarationId aliasOf(TypeId type) => DeclarationId(_heads[type.index]);
  List<TypeId> aliasArguments(TypeId type) => [
    for (var i = 0; i < count(type); i++) TypeId(item(type, i) >> 2),
  ];
  List<Variance> aliasVariances(TypeId type) => [
    for (var i = 0; i < count(type); i++) Variance.values[item(type, i) & 3],
  ];

  FunctionShape shapeOf(TypeId function) => FunctionShape(this, function);

  int positionalFields(TypeId record) => _heads[record.index];
  int namedFields(TypeId record) =>
      (count(record) - positionalFields(record)) ~/ 2;
  NamedType namedField(TypeId record, int index) {
    final at = positionalFields(record) + index * 2;
    return NamedType(NameId(item(record, at)), typeAt(record, at + 1));
  }

  // One of each.

  /// Classes and type parameters have numbers in a row. As places they would
  /// fill the table without a gap, and each search would walk to the end.
  static int _spreadOut(int hash) => hash * 0x9e3779b97f4a7c15 >>> 32;

  TypeId _intern(TypeKind kind, int head, List<int> items) {
    var hash = kind.index * 31 + head;
    for (final item in items) {
      hash = hash * 0x9e3779b1 + item & 0x3fffffffffff;
    }
    final mask = _table.length - 1;
    var at = _spreadOut(hash) & mask;
    while (_table[at] >= 0) {
      if (_isSame(_table[at], kind, head, items)) return TypeId(_table[at]);
      at = at + 1 & mask;
    }
    final type = _append(kind, head, items);
    _table[at] = type;
    if (_length * 2 > _table.length) _spread();
    return TypeId(type);
  }

  bool _isSame(int type, TypeKind kind, int head, List<int> items) {
    if (_kinds[type] != kind.index || _heads[type] != head) return false;
    final place = _places[type];
    if (_items[place] != items.length) return false;
    for (var i = 0; i < items.length; i++) {
      if (_items[place + 1 + i] != items[i]) return false;
    }
    return true;
  }

  int _append(TypeKind kind, int head, List<int> items) {
    final type = _length;
    if (type == _kinds.length) {
      final size = type * 2;
      _kinds = Uint8List(size)..setRange(0, type, _kinds);
      _heads = Uint32List(size)..setRange(0, type, _heads);
      _places = Uint32List(size)..setRange(0, type, _places);
      _looseness = Uint8List(size)..setRange(0, type, _looseness);
    }
    final place = _itemsLength, end = place + 1 + items.length;
    if (end > _items.length) {
      _items = Uint32List(end * 2)..setRange(0, place, _items);
    }
    _items[place] = items.length;
    _items.setAll(place + 1, items);
    _itemsLength = end;
    _kinds[type] = kind.index;
    _heads[type] = head;
    _places[type] = place;
    _length = type + 1;
    _looseness[type] = _looseningOf(TypeId(type), kind);
    return type;
  }

  int _looseningOf(TypeId type, TypeKind kind) {
    var loose = 0, isOpen = 0;
    void see(TypeId part) {
      final other = looseness(part);
      if (other > loose) loose = other;
      isOpen |=
          _looseness[part.index] & (_hasVariable | _hasUnknown | _hasAlias);
    }

    switch (kind) {
      case .variable:
        return _hasVariable;
      case .unknown:
        return _hasUnknown;
      case .bound:
        return depthOf(type) + 1;
      case .promoted:
        see(promotionOf(type));
        isOpen |= _hasVariable;
      case .futureOr || .nullable:
        see(partOf(type));
      case .interface:
        arguments(type).forEach(see);
      case .alias:
        isOpen = _hasAlias;
        aliasArguments(type).forEach(see);
      case .record:
        for (var i = 0; i < positionalFields(type); i++) {
          see(typeAt(type, i));
        }
        for (var i = 0; i < namedFields(type); i++) {
          see(namedField(type, i).type);
        }
      case .function:
        final shape = shapeOf(type);
        shape.parts.forEach(see);
        if (shape.variableCount > 0 && loose > 0) loose--;
      default:
        break;
    }
    return loose | isOpen;
  }

  void _spread() {
    final old = _table, size = old.length * 2;
    _table = Int32List(size)..fillRange(0, size, -1);
    for (var type = 0; type < _length; type++) {
      final place = _places[type];
      var hash = _kinds[type] * 31 + _heads[type];
      for (var i = 1; i <= _items[place]; i++) {
        hash = hash * 0x9e3779b1 + _items[place + i] & 0x3fffffffffff;
      }
      var at = _spreadOut(hash) & size - 1;
      while (_table[at] >= 0) {
        at = at + 1 & size - 1;
      }
      _table[at] = type;
    }
  }
}

/// The parts of a function type.
final class const FunctionShape(final Types _types, final TypeId type) {
  TypeId get result => _types.typeAt(type, 0);
  int get required => _types.item(type, 1);
  int get positionalCount => _types.item(type, 2);
  int get variableCount => _types._heads[type.index];

  TypeId bound(int index) => _types.typeAt(type, 3 + index);
  TypeId positional(int index) =>
      _types.typeAt(type, 3 + variableCount + index);

  int get _named => 3 + variableCount + positionalCount;
  int get namedCount => (_types.count(type) - _named) ~/ 2;
  NamedType named(int index) {
    final value = _types.item(type, _named + index * 2 + 1);
    return NamedType(
      NameId(_types.item(type, _named + index * 2)),
      TypeId(value >> 1),
      isRequired: value & 1 != 0,
    );
  }

  /// The parameter with this [name], or -1.
  int indexOf(NameId name) {
    for (var i = 0; i < namedCount; i++) {
      if (named(i).name == name) return i;
    }
    return -1;
  }

  Iterable<TypeId> get parts => [
    result,
    for (var i = 0; i < variableCount; i++) bound(i),
    for (var i = 0; i < positionalCount; i++) positional(i),
    for (var i = 0; i < namedCount; i++) named(i).type,
  ];
}
