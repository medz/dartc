import 'package:dartc_compiler/hir.dart';

import 'reduce.dart';

/// What is known where code is, beyond what is known at a place that every path
/// to it passes through.
final class Scope([final Scope? _outer]) {
  Map<Object, HirValue>? _known;

  /// The value known for [key].
  HirValue? operator [](Object key) {
    for (Scope? scope = this; scope != null; scope = scope._outer) {
      if (scope._known?[key] case final value?) return value;
    }
    return null;
  }

  void operator []=(Object key, HirValue value) => (_known ??= {})[key] = value;

  Map<HirValue, Set<HirClass>>? _classes;

  /// The classes that [value] can be of unless it is null, if they are known.
  Set<HirClass>? classesOf(HirValue value) {
    for (Scope? scope = this; scope != null; scope = scope._outer) {
      if (scope._classes?[value] case final classes?) return classes;
    }
    return classesOfMade(value);
  }

  void setClasses(HirValue value, Set<HirClass> classes) =>
      (_classes ??= {})[value] = classes;
}

/// What fields of objects and global variables hold, until something changes
/// them.
final class Memory([Memory? source]) {
  Map<(HirField, HirValue), HirValue>? _fields = switch (source?._fields) {
    final fields? => Map.of(fields),
    null => null,
  };
  Map<HirGlobal, HirValue>? _globals = switch (source?._globals) {
    final globals? => Map.of(globals),
    null => null,
  };

  HirValue? field(HirField field, HirValue object) =>
      _fields?[(field, unrefined(object))];
  HirValue? global(HirGlobal global) => _globals?[global];

  void setField(HirField field, HirValue object, HirValue value) {
    // Other values may be the same object.
    _fields?.removeWhere((key, _) => key.$1 == field);
    readField(field, object, value);
  }

  void readField(HirField field, HirValue object, HirValue value) =>
      (_fields ??= {})[(field, unrefined(object))] = value;

  void setGlobal(HirGlobal global, HirValue value) =>
      (_globals ??= {})[global] = value;

  /// Forgets what other functions may change.
  void clear() {
    _fields = null;
    _globals = null;
  }
}

/// What [Scope] knows for this key of an object: an unboxing of it.
Object unboxingOf(HirValue object) => ('unboxing', unrefined(object));

/// The classes that [value] can be of unless it is null, if how it is made
/// tells them.
Set<HirClass>? classesOfMade(HirValue value) => switch (value) {
  HirNew(:final target) ||
  HirNewArray(:final target) ||
  HirBox(:final target) => {target},
  HirStatic(:final object) => {object.target},
  HirRefine(:final classes) => classes,
  _ => null,
};

/// What tells that [instruction] always gives the same as others with an equal
/// key, or null if it may not.
Object? keyOf(HirInstruction instruction) => switch (instruction) {
  HirIntBinary(:final operator, :final left, :final right) => (
    operator,
    _part(left),
    _part(right),
  ),
  HirFloatBinary(:final operator, :final left, :final right) => (
    operator,
    _part(left),
    _part(right),
  ),
  HirBoolBinary(:final operator, :final left, :final right) => (
    operator,
    _part(left),
    _part(right),
  ),
  HirUnary(:final operator, :final operand) => (operator, _part(operand)),
  HirCompare(:final relation, :final left, :final right) => (
    relation,
    _part(left),
    _part(right),
  ),
  HirUnbox(:final field, :final object) => (field, _part(object)),
  HirLoad(:final field, :final object) when field.isFinal => (
    field,
    _part(object),
  ),
  HirLength(:final array) => ('length', _part(array)),
  HirIsInstance(:final test, :final object) => (test, _part(object)),
  HirHasClass(:final target, :final object) => (target, _part(object)),
  _ => null,
};

/// Constants are the same wherever they are made.
Object _part(HirValue value) => switch (value) {
  HirConst(value: final double number) => ('double', bitsOf(number)),
  HirConst(:final value) => ('constant', value),
  HirNull() => 'null',
  HirStatic(:final object) => object,
  HirRefine(:final value) => _part(value),
  _ => value,
};
