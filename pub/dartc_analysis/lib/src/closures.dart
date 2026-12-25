import 'ids.dart';
import 'rewriting.dart';
import 'types.dart';

/// Takes parts out of types, so that what is left is as close as can be.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/inference.md#L519-L615)
final class const Closures(
  final Types _types, {
  required final TypeId _objectOrNull,
  required final TypeId _function,
}) {
  /// The largest type below all that the schema [type] can stand for.
  TypeId least(TypeId type) =>
      _types.isKnown(type) ? type : _of(type, _isUnknown, isGreatest: false);

  /// The smallest type above all that the schema [type] can stand for.
  TypeId greatest(TypeId type) =>
      _types.isKnown(type) ? type : _of(type, _isUnknown, isGreatest: true);

  bool _isUnknown(TypeId type) => type == TypeId.unknown;

  TypeId leastWithout(TypeId type, VariableId first, int count) =>
      _without(type, first, count, isGreatest: false);

  TypeId greatestWithout(TypeId type, VariableId first, int count) =>
      _without(type, first, count, isGreatest: true);

  TypeId _without(
    TypeId type,
    VariableId first,
    int count, {
    required bool isGreatest,
  }) {
    if (count == 0 || !_types.isOpen(type)) return type;
    bool isOut(TypeId type) {
      final kind = _types.kind(type);
      if (kind != .variable && kind != .promoted) return false;
      final index = _types.variableOf(type).index - first.index;
      return index >= 0 && index < count;
    }

    return _of(type, isOut, isGreatest: isGreatest);
  }

  TypeId _of(
    TypeId type,
    bool Function(TypeId type) isOut, {
    required bool isGreatest,
  }) {
    if (isOut(type)) return isGreatest ? _objectOrNull : TypeId.never;
    if (_types.kind(type) == .function) {
      final shape = _types.shapeOf(type);
      for (var i = 0; i < shape.variableCount; i++) {
        final bound = shape.bound(i);
        // Nothing is known of this bound, and any type has the greatest one.
        if (isGreatest && bound == TypeId.unknown) continue;
        if (_of(bound, isOut, isGreatest: isGreatest) != bound) {
          return isGreatest ? _function : TypeId.never;
        }
      }
    }
    return _types.mapParts(
      type,
      (part) => _of(part, isOut, isGreatest: isGreatest),
      mapParameter: (part) => _of(part, isOut, isGreatest: !isGreatest),
    );
  }
}
