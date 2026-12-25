import 'dart:typed_data';

import 'package:dartc_syntax/dartc_syntax.dart';

import '../ids.dart';
import '../tables.dart';

enum ConstantKind() {
  none,
  unknown,
  nullValue,
  falseValue,
  trueValue,
  integer,
  floating,
  text,

  /// A name, with the library of a private one.
  symbol,

  /// The type that a type literal is about.
  type,

  /// A collection of a type with its elements, or with keys and values.
  list,
  set,
  map,

  /// The names of the fields and then the values.
  record,

  /// An instance of a type with its fields and their values.
  instance,

  /// A value of an enum with its fields and their values.
  enumValue,

  /// A function of a library or a class with its type arguments.
  function,

  /// A constructor as a function: its class type, its type arguments.
  constructor,
}

/// The constants of a program, each of them once.
final class Constants() {
  this {
    for (final kind in ConstantKind.values.take(5)) {
      _intern(kind, 0, const []);
    }
  }

  final _kinds = Column(), _heads = Column(), _places = Column();
  final _lists = Lists();
  int _length = 0;
  Int32List _table = Int32List(1 << 8)..fillRange(0, 1 << 8, -1);

  final _integers = <int>[], _texts = <String>[];
  final _floats = <double>[];
  final _byInteger = <int, ConstantId>{}, _byText = <String, ConstantId>{};

  /// The numbers by their bits, so that 0.0 is not -0.0.
  final _byFloat = <(int, int), ConstantId>{};

  int get length => _length;

  ConstantKind kind(ConstantId value) =>
      ConstantKind.values[_kinds[value.index]];

  // Making constants.

  ConstantId integer(int value) => _byInteger[value] ??= () {
    _integers.add(value);
    return _intern(.integer, _integers.length - 1, const []);
  }();

  ConstantId floating(double value) {
    final bits = Uint32List.sublistView(Float64List(1)..[0] = value);
    return _byFloat[(bits[0], bits[1])] ??= () {
      _floats.add(value);
      return _intern(.floating, _floats.length - 1, const []);
    }();
  }

  ConstantId text(String value) => _byText[value] ??= () {
    _texts.add(value);
    return _intern(.text, _texts.length - 1, const []);
  }();

  /// The symbol [name], which has the number of its [library] after
  /// 0 if it is private.
  ConstantId symbol(NameId name, [int library = 0]) =>
      _intern(.symbol, name.index, [library]);

  ConstantId type(TypeId type) => _intern(.type, type.index, const []);

  ConstantId collection(
    ConstantKind kind,
    TypeId type,
    List<ConstantId> items,
  ) => _intern(kind, type.index, items as List<int>);

  /// A record whose last fields have [names], in the order of those.
  ConstantId record(List<NameId> names, List<ConstantId> values) => _intern(
    .record,
    names.length,
    [...names as List<int>, ...values as List<int>],
  );

  /// An instance of [type], or the value [id] of an enum. The numbers of
  /// [fields] and their values take turns.
  ConstantId instance(
    TypeId type,
    List<int> fields, [
    DeclarationId id = .none,
  ]) => id == .none
      ? _intern(.instance, type.index, fields)
      : _intern(.enumValue, id.index, [type.index, ...fields]);

  ConstantId function(DeclarationId id, [List<TypeId> arguments = const []]) =>
      _intern(.function, id.index, arguments as List<int>);

  /// The function [value] with [arguments] for its type parameters.
  ConstantId applied(ConstantId value, List<TypeId> arguments) =>
      _intern(kind(value), _heads[value.index], arguments as List<int>);

  /// The constructor [name] of [type] as a function. If it was named by an
  /// [alias] that is not only another name of the class, it is another function.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.15/constructor-tearoffs/feature-specification.md#L176-L204)
  ConstantId constructor(
    NameId name,
    TypeId type, {
    required bool isOpen,
    DeclarationId alias = .none,
  }) => _intern(.constructor, name.index, [
    type.index,
    isOpen ? 1 : 0,
    alias.index,
  ]);

  // Reading constants.

  int integerOf(ConstantId value) => _integers[_heads[value.index]];
  double floatOf(ConstantId value) => _floats[_heads[value.index]];
  String textOf(ConstantId value) => _texts[_heads[value.index]];
  NameId nameOf(ConstantId value) => NameId(_heads[value.index]);

  /// The number of the library that the name of a symbol is private to, or
  /// null.
  int? privacyOf(ConstantId symbol) {
    final number = _items(symbol).first;
    return number == 0 ? null : number - 1;
  }

  DeclarationId declarationOf(ConstantId value) =>
      DeclarationId(_heads[value.index]);

  /// The type of a collection or an instance, or that a type literal is about.
  TypeId typeOf(ConstantId value) => switch (kind(value)) {
    .enumValue || .constructor => TypeId(_items(value).first),
    _ => TypeId(_heads[value.index]),
  };

  /// The type arguments of a function.
  List<TypeId> argumentsOf(ConstantId value) => _items(value) as List<TypeId>;

  /// Whether a constructor has the type parameters of its class still open.
  bool isOpen(ConstantId value) => _items(value)[1] != 0;

  /// The alias that a constructor is named by, if that matters, or none.
  DeclarationId aliasOf(ConstantId value) => DeclarationId(_items(value).last);

  /// The elements of a collection.
  List<ConstantId> itemsOf(ConstantId value) =>
      _items(value) as List<ConstantId>;

  ({List<NameId> names, List<ConstantId> values}) fieldsOf(ConstantId record) {
    final items = _items(record), count = _heads[record.index];
    return (
      names: items.sublist(0, count) as List<NameId>,
      values: items.sublist(count) as List<ConstantId>,
    );
  }

  /// The value of the [field] of an instance, or none.
  ConstantId fieldOf(ConstantId value, DeclarationId field) {
    final items = _items(value);
    for (var i = kind(value) == .enumValue ? 1 : 0; i < items.length; i += 2) {
      if (items[i] == field.index) return ConstantId(items[i + 1]);
    }
    return .none;
  }

  List<int> _items(ConstantId value) => _lists.all(_places[value.index]);

  // Finding what is there.

  ConstantId _intern(ConstantKind kind, int head, List<int> items) {
    var hash = head * 31 + kind.index;
    for (final item in items) {
      hash = (hash * 31 + item) & 0x3fffffff;
    }
    hash ^= hash >> 15;
    final mask = _table.length - 1;
    var at = hash & mask;
    for (; _table[at] >= 0; at = at + 1 & mask) {
      if (_isSame(_table[at], kind, head, items)) return ConstantId(_table[at]);
    }
    final index = _length++;
    _table[at] = index;
    _kinds[index] = kind.index;
    _heads[index] = head;
    _places[index] = _lists.add(items);
    if (_length * 2 > _table.length) _spread();
    return ConstantId(index);
  }

  bool _isSame(int index, ConstantKind kind, int head, List<int> items) {
    if (_kinds[index] != kind.index || _heads[index] != head) return false;
    final place = _places[index];
    if (_lists.count(place) != items.length) return false;
    for (var i = 0; i < items.length; i++) {
      if (_lists.item(place, i) != items[i]) return false;
    }
    return true;
  }

  void _spread() {
    final size = _table.length * 2, mask = size - 1;
    _table = Int32List(size)..fillRange(0, size, -1);
    for (var index = 0; index < _length; index++) {
      var hash = _heads[index] * 31 + _kinds[index];
      for (final item in _lists.all(_places[index])) {
        hash = (hash * 31 + item) & 0x3fffffff;
      }
      hash ^= hash >> 15;
      var at = hash & mask;
      while (_table[at] >= 0) {
        at = at + 1 & mask;
      }
      _table[at] = index;
    }
  }
}
