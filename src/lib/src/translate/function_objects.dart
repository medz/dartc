import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
// Only the analyzer's function state retains the generic tear-off.
// ignore: implementation_imports
import 'package:analyzer/src/dart/constant/value.dart'
    show DartObjectImpl, FunctionState;
import 'package:dartc_compiler/hir.dart';

import 'builder.dart';
import 'closure_table.dart';
import 'type_table.dart';

/// The objects that functions and constructors of libraries and classes are.
final class FunctionObjects(
  final ClosureTable _closures,
  final TypeTable _types,

  /// Whether the program declares a function.
  final bool Function(ExecutableElement element) _declares,
) {
  /// The object that [element], as a function of [type], is, if the program
  /// declares it.
  HirConstObject? of(ExecutableElement element, FunctionType type) {
    if (!_declares(element)) return null;
    return type.typeParameters.isEmpty
        ? _closures.constant(element, null)
        : _closures.generic(element, type);
  }

  /// The function represented by [object], including its type arguments.
  HirConstObject? constant(DartObject object) {
    final element = object.toFunctionValue()?.baseElement;
    if (element == null || !_declares(element)) return null;
    final state = (object as DartObjectImpl).state as FunctionState;
    final type = object.type as FunctionType;
    if (type.typeParameters.isNotEmpty) return _closures.generic(element, type);
    final given = state.typeArguments ?? const <DartType>[];
    final types = _types.list(given);
    if (types == null) return null;
    final list = types.value as HirConstObject?;
    if (state.genericAliasType case final original?) {
      return _closures.constantPartial(
        _closures.generic(element, original),
        list!,
        given.length,
      );
    }
    return _closures.constant(element, list);
  }

  /// [element] with the type arguments [types].
  HirValue? instantiate(
    FunctionBuilder builder,
    ExecutableElement element,
    List<DartType> types,
  ) {
    if (!_declares(element)) return null;
    if (_types.list(types) case final found?) {
      return builder.add(
        HirStatic(_closures.constant(element, found.value as HirConstObject?)),
      );
    }
    final list = _types.listValue(builder, types);
    if (list == null) return null;
    final class_ = _closures.static(element).class_;
    final object = builder.create(class_);
    builder.add(HirStore(class_.fields.single, object, list));
    return object;
  }
}
