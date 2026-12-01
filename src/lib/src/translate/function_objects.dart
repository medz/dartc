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
  HirConstObject? of(ExecutableElement element, FunctionType type) =>
      _declares(element) ? _closures.function(element, type) : null;

  /// The function represented by [object], including its type arguments.
  HirConstObject? constant(DartObject object) {
    final element = object.toFunctionValue()?.baseElement;
    if (element == null || !_declares(element)) return null;
    final state = (object as DartObjectImpl).state as FunctionState;
    final type = object.type as FunctionType;
    if (type.typeParameters.isNotEmpty) {
      return _closures.function(element, type);
    }
    return _constant(
      _closures.function(element, state.genericAliasType),
      state.typeArguments ?? const [],
    );
  }

  HirConstObject? _constant(HirConstObject function, List<DartType> types) {
    if (types.isEmpty) return function;
    final list = _types.list(types)?.value;
    return list is HirConstObject
        ? _closures.constantPartial(function, list, types.length)
        : null;
  }

  /// [element] with the type arguments [types].
  HirValue? instantiate(
    FunctionBuilder builder,
    ExecutableElement element,
    List<DartType> types,
  ) {
    if (!_declares(element)) return null;
    final function = _closures.function(element);
    if (_constant(function, types) case final constant?) {
      return builder.add(HirStatic(constant));
    }
    final list = _types.listValue(builder, types);
    return list == null
        ? null
        : _closures.partial(builder, builder.add(HirStatic(function)), (
            list,
            types.length,
          ));
  }
}
