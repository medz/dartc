import 'ids.dart';
import 'rewriting.dart';
import 'tables.dart';
import 'types.dart';

/// What the classes of a program tell of their types.
abstract interface class Hierarchy() {
  ClassId get object;
  ClassId get future;
  ClassId get function;
  ClassId get record;

  /// The type of the class [superclass] that every value of the interface
  /// [type] has, or [TypeId.none].
  TypeId supertypeOf(TypeId type, ClassId superclass);

  /// The types of all classes above [type], in its own type parameters.
  List<TypeId> supertypesOf(ClassId type);

  /// How far [type] is from `Object` at most.
  int depthOf(ClassId type);

  /// Whether no value of the interface [type] is null. Those of an extension
  /// type can be.
  bool isObject(TypeId type);
}

/// Which types are subtypes of which.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/subtyping.md#L132-L255)
final class Subtypes(final Types _types, final Hierarchy _classes) {
  /// The bounds of the type parameters of the function types around, the
  /// innermost at the end.
  final _around = <List<TypeId>>[];

  final _known = PairAnswers();

  bool isSubtype(TypeId a, TypeId b) {
    if (a == b) return true;
    final kindA = _types.kind(a), kindB = _types.kind(b);
    if (!_isLong(a, b, kindA, kindB)) return _ask(a, b, kindA, kindB);
    return _known.of(a.index, b.index) ??
        _known.set(a.index, b.index, _ask(a, b, kindA, kindB));
  }

  bool areEqual(TypeId a, TypeId b) =>
      a == b || isSubtype(a, b) && isSubtype(b, a);

  /// Whether [type] is a supertype of all others.
  bool isTop(TypeId type) => switch (_types.kind(type)) {
    .dynamicType || .voidType => true,
    .nullable =>
      isTop(_types.partOf(type)) || isObjectType(_types.partOf(type)),
    .futureOr => isTop(_types.partOf(type)),
    _ => false,
  };

  /// Whether [type] is the same as `Object`.
  bool isObjectType(TypeId type) => switch (_types.kind(type)) {
    .interface => _types.classOf(type) == _classes.object,
    .futureOr => isObjectType(_types.partOf(type)),
    _ => false,
  };

  /// Whether [type] is a subtype of `Never`.
  bool isBottom(TypeId type) => switch (_types.kind(type)) {
    .never => true,
    .variable => isBottom(_types.boundOf(_types.variableOf(type))),
    .promoted => isBottom(_types.promotionOf(type)),
    _ => false,
  };

  /// Whether [type] has null alone.
  bool isNull(TypeId type) => switch (_types.kind(type)) {
    .nullType => true,
    .nullable => isNull(_types.partOf(type)) || isBottom(_types.partOf(type)),
    _ => false,
  };

  /// Whether a value of [type] can only be null, whatever its type parameters
  /// are.
  bool isAlwaysNull(TypeId type) => isSubtype(type, TypeId.nullType);

  /// Whether null can be a value of [type], whatever its type parameters are.
  bool canBeNull(TypeId type) => !isObject(type);

  /// Whether null is a value of [type].
  bool isNullable(TypeId type) => isSubtype(TypeId.nullType, type);

  /// [type] without null.
  TypeId nonNull(TypeId type) {
    switch (_types.kind(type)) {
      case .nullType:
        return TypeId.never;
      case .nullable:
        return nonNull(_types.partOf(type));
      case .variable || .promoted:
        final variable = _types.variableOf(type);
        final known = _types.kind(type) == .promoted
            ? _types.promotionOf(type)
            : _types.boundOf(variable);
        final part = nonNull(known);
        return part == known ? type : _types.promoted(variable, part);
      default:
        return type;
    }
  }

  /// Whether an answer is worth keeping: it takes several others, which can be
  /// the same again and again, and does not depend on the function types around.
  bool _isLong(TypeId a, TypeId b, TypeKind kindA, TypeKind kindB) =>
      (kindA == .futureOr ||
          kindB == .futureOr ||
          kindA == kindB &&
              (kindA == .function ||
                  kindA == .record ||
                  kindA == .interface && _types.count(b) > 0)) &&
      _types.looseness(a) == 0 &&
      _types.looseness(b) == 0;

  bool _ask(TypeId a, TypeId b, TypeKind kindA, TypeKind kindB) {
    if (kindB == .dynamicType || kindB == .voidType || kindA == .never) {
      return true;
    }
    if (kindB == .nullable && isObjectType(_types.partOf(b))) return true;
    if (kindA == .dynamicType || kindA == .voidType) {
      return isSubtype(_types.nullable(_types.interface(_classes.object)), b);
    }
    if (kindB == .interface && isObjectType(b)) return isObject(a);
    if (kindA == .nullType) return _isNullIn(b, kindB);
    if (kindA == .futureOr) {
      final part = _types.partOf(a);
      return isSubtype(_futureOf(part), b) && isSubtype(part, b);
    }
    if (kindA == .nullable) {
      return isSubtype(TypeId.nullType, b) && isSubtype(_types.partOf(a), b);
    }
    return switch (kindB) {
      .promoted =>
        isSubtype(a, _types.variable(_types.variableOf(b))) &&
            isSubtype(a, _types.promotionOf(b)),
      .futureOr =>
        isSubtype(a, _futureOf(_types.partOf(b))) ||
            isSubtype(a, _types.partOf(b)) ||
            _isBoundBelow(a, kindA, b),
      .nullable => isSubtype(a, _types.partOf(b)) || _isBoundBelow(a, kindA, b),
      _ when kindA == .promoted && kindB == .variable =>
        _types.variableOf(a) == _types.variableOf(b) ||
            isSubtype(_types.promotionOf(a), b),
      _ when kindA == .variable || kindA == .bound || kindA == .promoted =>
        _isBoundBelow(a, kindA, b),
      _ => _isPlainSubtype(a, b, kindA, kindB),
    };
  }

  TypeId _futureOf(TypeId type) => _types.interface(_classes.future, [type]);

  /// Whether what is known of the type parameter [a] is a subtype of [b].
  bool _isBoundBelow(TypeId a, TypeKind kind, TypeId b) => switch (kind) {
    .variable =>
      !_isOwnBound(a) && isSubtype(_types.boundOf(_types.variableOf(a)), b),
    .promoted => isSubtype(_types.promotionOf(a), b),
    .bound => isSubtype(_boundOf(a), b),
    _ => false,
  };

  /// Whether the bound of the type parameter [a] is `FutureOr` of itself, which
  /// tells no more of it.
  bool _isOwnBound(TypeId a) {
    final bound = _types.boundOf(_types.variableOf(a));
    return _types.kind(bound) == .futureOr && _types.partOf(bound) == a;
  }

  TypeId _boundOf(TypeId a) {
    final depth = _types.depthOf(a);
    final bound = _around[_around.length - 1 - depth][_types.indexOf(a)];
    // The bound names type parameters from the place of its own function type.
    return _types.deepen(bound, depth);
  }

  bool _isNullIn(TypeId type, TypeKind kind) => switch (kind) {
    .nullType || .nullable => true,
    .futureOr => isSubtype(TypeId.nullType, _types.partOf(type)),
    _ => false,
  };

  /// Whether every value of [type] is an object, and none is null.
  bool isObject(TypeId type) => switch (_types.kind(type)) {
    .nullType || .dynamicType || .voidType || .nullable || .none => false,
    .variable =>
      !_isOwnBound(type) && isObject(_types.boundOf(_types.variableOf(type))),
    .bound => isObject(_boundOf(type)),
    .promoted => isObject(_types.promotionOf(type)),
    .futureOr => isObject(_types.partOf(type)),
    .interface => _classes.isObject(type),
    _ => true,
  };

  bool _isPlainSubtype(TypeId a, TypeId b, TypeKind kindA, TypeKind kindB) {
    if (kindB == .interface) {
      final wanted = _types.classOf(b);
      if (kindA == .function) return wanted == _classes.function;
      if (kindA == .record) return wanted == _classes.record;
      if (kindA != .interface) return false;
      final own = _types.classOf(a) == wanted
          ? a
          : _classes.supertypeOf(a, wanted);
      if (own == TypeId.none) return false;
      for (var i = 0; i < _types.count(b); i++) {
        if (!isSubtype(_types.typeAt(own, i), _types.typeAt(b, i))) {
          return false;
        }
      }
      return true;
    }
    if (kindA != kindB) return false;
    if (kindA == .record) return _isRecordSubtype(a, b);
    return kindA == .function && _isFunctionSubtype(a, b);
  }

  bool _isRecordSubtype(TypeId a, TypeId b) {
    if (_types.positionalFields(a) != _types.positionalFields(b) ||
        _types.namedFields(a) != _types.namedFields(b)) {
      return false;
    }
    for (var i = 0; i < _types.positionalFields(a); i++) {
      if (!isSubtype(_types.typeAt(a, i), _types.typeAt(b, i))) return false;
    }
    for (var i = 0; i < _types.namedFields(a); i++) {
      final own = _types.namedField(a, i), wide = _types.namedField(b, i);
      if (own.name != wide.name || !isSubtype(own.type, wide.type)) {
        return false;
      }
    }
    return true;
  }

  bool _isFunctionSubtype(TypeId a, TypeId b) {
    final own = _types.shapeOf(a), wide = _types.shapeOf(b);
    final count = own.variableCount;
    if (count != wide.variableCount ||
        own.required > wide.required ||
        own.positionalCount < wide.positionalCount) {
      return false;
    }
    if (count == 0) return _fits(own, wide);
    _around.add([for (var i = 0; i < count; i++) own.bound(i)]);
    var fits = true;
    for (var i = 0; fits && i < count; i++) {
      fits = areEqual(own.bound(i), wide.bound(i));
    }
    fits = fits && _fits(own, wide);
    _around.removeLast();
    return fits;
  }

  bool _fits(FunctionShape own, FunctionShape wide) {
    if (!isSubtype(own.result, wide.result)) return false;
    for (var i = 0; i < wide.positionalCount; i++) {
      if (!isSubtype(wide.positional(i), own.positional(i))) return false;
    }
    for (var i = 0; i < wide.namedCount; i++) {
      final other = wide.named(i), index = own.indexOf(other.name);
      if (index < 0 || !isSubtype(other.type, own.named(index).type)) {
        return false;
      }
    }
    for (var i = 0; i < own.namedCount; i++) {
      final parameter = own.named(i);
      if (!parameter.isRequired) continue;
      final index = wide.indexOf(parameter.name);
      if (index < 0 || !wide.named(index).isRequired) return false;
    }
    return true;
  }
}
