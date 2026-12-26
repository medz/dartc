import 'elements.dart';
import 'model.dart';
import 'types.dart';

/// What the type parameters of some source text stand for.
final class Binding._(
  final Model _model,
  final List<TypeParameterElement> _parameters,
  final List<DartType> _types,
) {
  late final _resolved = <DartType, DartType>{};

  @override
  late final int hashCode = Object.hashAll([
    if (_parameters.isNotEmpty) _parameters.first.variable.index,
    for (final type in _types) type.id.index,
  ]);

  @override
  bool operator ==(Object other) {
    if (other is! Binding || other._types.length != _types.length) return false;
    for (var i = 0; i < _types.length; i++) {
      if (!identical(_types[i], other._types[i]) ||
          !identical(_parameters[i], other._parameters[i])) {
        return false;
      }
    }
    return true;
  }

  /// The run-time type that [type] stands for. A narrowed type parameter gives
  /// the narrower type.
  DartType resolve(DartType type) =>
      type.isOpen ? _resolved[type] ??= _resolve(type) : type.normal;

  DartType _resolve(DartType type) {
    final result = substitute(type, _parameters, _types).normal;
    if (type case TypeParameterType(:final narrowed?)) {
      final other = resolve(narrowed);
      if (!_model.isSubtypeOf(result, other)) return other;
    }
    return result;
  }
}

/// The bindings that are in use, each of them once.
final class Bindings(final Model _model) {
  final _all = <Binding, Binding>{};

  Binding of(List<TypeParameterElement> parameters, List<DartType> types) {
    final own = Binding._(_model, parameters, types);
    return _all[own] ??= own;
  }
}
