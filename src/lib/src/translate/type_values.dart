import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:dartc_compiler/hir.dart';

import 'arrays.dart';
import 'builder.dart';
import 'constant_table.dart';
import 'scope.dart';
import 'type_table.dart';
import 'types.dart';

/// Types, lists and records as values, with the classes of the runtime that
/// they need.
mixin TypeValues implements ProgramScope {
  TypeTable get typeTable;
  ConstantTable get constants;
  LibraryElement get core;

  @override
  HirValue record(
    FunctionBuilder builder,
    List<String> names,
    List<HirValue> values,
  ) => newArray(
    builder,
    createdClass(recordClass),
    builder.add(this.names(names)),
    values,
  );

  @override
  HirInstruction names(List<String> names) {
    createdClass(recordClass);
    return HirStatic(constants.strings(names));
  }

  /// The objects of the types that no class but their own is of, which
  /// type arguments often are, and the tests for these classes.
  Map<HirConstObject, HirTypeTest> sealedTypes() {
    _prepare();
    return {
      for (final name in const ['int', 'String', 'double', 'bool'])
        if (core.getClass(name) case final class_?)
          typeTable.constant(class_.thisType)!: testOf(class_),
    };
  }

  /// The objects of the types that every value is of.
  Set<HirConstObject> topTypes() {
    _prepare();
    final types = core.typeProvider;
    return {
      for (final type in [
        types.dynamicType,
        types.voidType,
        types.objectQuestionType,
      ])
        typeTable.constant(type)!,
    };
  }

  @override
  HirValue? typeValue(FunctionBuilder builder, DartType type) {
    _prepare();
    return typeTable.value(builder, type);
  }

  @override
  HirConstObject? typeObject(DartType type) {
    _prepare();
    final own = typeTable.constant(type);
    if (own == null) return null;
    final class_ = core.classForRole('type');
    final target = createdClass(class_);
    return constants.canonical(
      class_,
      HirConstObject(target, {target.fields.single: own}),
    );
  }

  @override
  HirValue? tearOffType(
    FunctionBuilder builder,
    ExecutableElement element, {
    FunctionType? asType,
    bool instanceMethod = false,
    Set<FormalParameterElement> unchecked = const {},
  }) {
    _prepare();
    return typeTable.tearOffType(
      builder,
      element,
      asType: asType,
      instanceMethod: instanceMethod,
      unchecked: unchecked,
    );
  }

  @override
  HirValue? typeList(FunctionBuilder builder, List<DartType> types) {
    _prepare();
    return typeTable.listValue(builder, types);
  }

  @override
  HirValue list(FunctionBuilder builder, DartType type, List<HirValue> values) {
    final types = typeList(builder, [type])!;
    final class_ = createdClass(core.classForRole('list'));
    return newArray(builder, class_, types, values);
  }

  /// Makes the classes that describe types part of the program.
  void _prepare() {
    for (final name in const ['BasicType', 'VariableType']) {
      createdClass(runtimeClass(name));
    }
  }
}
