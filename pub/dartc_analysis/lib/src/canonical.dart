import 'ids.dart';
import 'rewriting.dart';
import 'subtypes.dart';
import 'types.dart';

/// One type for all that have the same values.
final class Canonical(
  final Types _types,
  final Hierarchy _classes,
  final Subtypes _subtypes,
) {
  late final TypeId _object = _types.interface(_classes.object);
  late final TypeId _objectOrNull = _types.nullable(_object);

  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/normalization.md#L32-L129)
  TypeId normalize(TypeId type) {
    switch (_types.kind(type)) {
      case .futureOr:
        final part = normalize(_types.partOf(type));
        if (_subtypes.isTop(part) || part == _object) return part;
        final future = _types.interface(_classes.future, [part]);
        return switch (part) {
          TypeId.never => future,
          TypeId.nullType => _types.nullable(future),
          _ => _types.futureOr(part),
        };
      case .nullable:
        final part = normalize(_types.partOf(type));
        if (_subtypes.isTop(part)) return part;
        if (part == TypeId.never) return TypeId.nullType;
        final isNullable =
            _types.kind(part) == .futureOr &&
            _subtypes.isSubtype(TypeId.nullType, _types.partOf(part));
        return isNullable ? part : _types.nullable(part);
      case .variable:
        final bound = _types.boundOf(_types.variableOf(type));
        return bound != type && _isNever(bound) ? TypeId.never : type;
      case .promoted:
        final part = normalize(_types.promotionOf(type));
        final variable = _types.variableOf(type);
        if (part == TypeId.never) return part;
        return _subtypes.isSubtype(_types.boundOf(variable), part)
            ? _types.variable(variable)
            : _types.promoted(variable, part);
      default:
        return _types.mapParts(type, normalize);
    }
  }

  bool _isNever(TypeId bound) =>
      bound == TypeId.never ||
      _types.kind(bound) == .variable &&
          _isNever(_types.boundOf(_types.variableOf(bound)));

  /// The one type that two are which are the same but for their top types, or
  /// [TypeId.none].
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/feature-specification.md#L1889-L1935)
  TypeId merge(TypeId a, TypeId b) {
    final merged = _merge(normalize(a), normalize(b));
    if (_types.kind(merged) != .function) return merged;
    final shape = _types.shapeOf(merged);
    final own = _types.shapeOf(a), other = _types.shapeOf(b);
    return _types.withBounds(shape, [
      for (var i = 0; i < shape.variableCount; i++)
        // Normalizing made it the same as no bound.
        shape.bound(i) == _objectOrNull &&
                own.bound(i) != _objectOrNull &&
                other.bound(i) != _objectOrNull
            ? _types.twiceNullable(_objectOrNull)
            : shape.bound(i),
    ]);
  }

  TypeId _merge(TypeId a, TypeId b) {
    if (a == b) return a;
    if (_isPlainTop(a) && _isPlainTop(b)) return _objectOrNull;
    if (_types.kind(a) != _types.kind(b)) return TypeId.none;
    List<TypeId> partsOf(TypeId type) {
      final parts = <TypeId>[];
      _types.mapParts(type, (part) {
        parts.add(part);
        return part;
      });
      return parts;
    }

    final partsA = partsOf(a), partsB = partsOf(b);
    if (partsA.length != partsB.length) return TypeId.none;
    final merged = [
      for (var i = 0; i < partsA.length; i++) _merge(partsA[i], partsB[i]),
    ];
    if (merged.contains(TypeId.none)) return TypeId.none;
    // What is not a part, such as the class, has to be the same, too.
    TypeId withMerged(TypeId type) {
      var next = 0;
      return _types.mapParts(type, (_) => merged[next++]);
    }

    final type = withMerged(a);
    return withMerged(b) == type ? type : TypeId.none;
  }

  bool _isPlainTop(TypeId type) =>
      type == TypeId.dynamicType ||
      type == TypeId.voidType ||
      type == _objectOrNull;
}
