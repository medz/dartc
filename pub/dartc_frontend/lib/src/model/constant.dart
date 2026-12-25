import 'package:dartc_analysis/dartc_analysis.dart';

import 'elements.dart';
import 'model.dart';
import 'types.dart';

/// A value that is known before the program starts. Constants that are the same
/// have one object.
final class Constant(final Model model, final ConstantId id) {
  Constants get _all => model.program.constants.constants;

  late final ConstantKind kind = _all.kind(id);
  late final DartType type = model.type(model.program.constants.typeOf(id));

  Constant _other(ConstantId id) => model.constant(id);

  bool get isNull => kind == .nullValue;
  bool? get boolean => switch (kind) {
    .trueValue => true,
    .falseValue => false,
    _ => null,
  };
  int? get integer => kind == .integer ? _all.integerOf(id) : null;
  double? get floating => kind == .floating ? _all.floatOf(id) : null;
  late final String? text = kind == .text ? _all.textOf(id) : null;

  /// The type that a type literal is about.
  DartType? get about => kind == .type ? model.type(_all.typeOf(id)) : null;

  /// The name of a symbol, and the library of a private one.
  String? get symbol => kind == .symbol ? model.text(_all.nameOf(id)) : null;
  LibraryElement? get privacy => switch (_all.privacyOf(id)) {
    null => null,
    final number => model.library(model.declarations.libraries[number]),
  };

  late final List<Constant>? elements = kind == .list ? _items : null;
  late final List<Constant>? members = kind == .set ? _items : null;
  late final ({List<Constant> keys, List<Constant> values})? entries =
      kind == .map
      ? (
          keys: [for (var i = 0; i < _items.length; i += 2) _items[i]],
          values: [for (var i = 1; i < _items.length; i += 2) _items[i]],
        )
      : null;
  late final List<Constant> _items = [
    for (final item in _all.itemsOf(id)) _other(item),
  ];

  late final ({List<Constant> positional, Map<String, Constant> named})?
  fields = kind == .record ? _fields() : null;

  ({List<Constant> positional, Map<String, Constant> named}) _fields() {
    final (:names, :values) = _all.fieldsOf(id);
    final count = values.length - names.length;
    return (
      positional: [for (final value in values.take(count)) _other(value)],
      named: {
        for (final (i, name) in names.indexed)
          model.text(name): _other(values[count + i]),
      },
    );
  }

  /// The value of [field] in this instance.
  Constant? operator [](FieldElement field) =>
      switch (_all.fieldOf(id, field.id)) {
        .none => null,
        final value => _other(value),
      };

  /// The value of the field that is called [name].
  Constant? field(String name) {
    final type = this.type;
    if (type is! InterfaceType) return null;
    final field = type.element.fields.where((f) => f.name == name).firstOrNull;
    return field == null ? null : this[field];
  }

  /// Whether this is an instance of the class that `dart:ffi` calls [name].
  bool isForeign(String name) => switch (type) {
    InterfaceType(:final element) =>
      element.name == name && element.library.isForeign,
    _ => false,
  };

  /// The place of this value among those of its enum.
  late final int? enumIndex = kind == .enumValue
      ? ((type as InterfaceType).element as EnumElement).constants.indexWhere(
          (c) => c.id == _all.declarationOf(id),
        )
      : null;

  /// The function that this is, with what its type parameters stand for if
  /// something does, and the alias that gives it others.
  late final ConstantFunction? function = switch (kind) {
    .function => (
      element: model.elementOf(_all.declarationOf(id))! as ExecutableElement,
      types: [for (final type in _all.argumentsOf(id)) model.type(type)],
      alias: null,
    ),
    .constructor => _constructor(),
    _ => null,
  };

  ConstantFunction _constructor() {
    final type = model.type(_all.typeOf(id)) as InterfaceType;
    return (
      element: type.element.getConstructor(model.text(_all.nameOf(id)))!,
      types: _all.isOpen(id) ? const [] : type.typeArguments,
      alias: switch (_all.aliasOf(id)) {
        .none => null,
        final alias => model.elementOf(alias)! as TypeAliasElement,
      },
    );
  }
}

typedef ConstantFunction = ({
  ExecutableElement element,
  List<DartType> types,
  TypeAliasElement? alias,
});
