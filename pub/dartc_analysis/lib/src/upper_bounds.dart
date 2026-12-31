import 'dart:math';

import 'closures.dart';
import 'ids.dart';
import 'rewriting.dart';
import 'subtypes.dart';
import 'types.dart';

/// The upper and the lower bounds of two types, or of two schemas.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/upper-lower-bounds.md#L66-L340)
final class UpperBounds(
  final Types _types,
  final Hierarchy _classes,
  final Subtypes _subtypes,
  final Closures _closures,
) {
  late final TypeId _object = _types.interface(_classes.object);
  late final TypeId _function = _types.interface(_classes.function);
  late final TypeId _record = _types.interface(_classes.record);

  /// Whether what [a] can stand for is below [b] in any case.
  bool _isBelow(TypeId a, TypeId b) =>
      _subtypes.isSubtype(_closures.least(a), _closures.least(b));

  bool _isUnder(TypeId a, TypeId b) =>
      _subtypes.isSubtype(_closures.greatest(a), _closures.greatest(b));

  TypeId up(TypeId a, TypeId b) {
    if (a == b || b == TypeId.unknown) return a;
    if (a == TypeId.unknown) return b;
    final special =
        _pick(a, b, _subtypes.isTop, (a, b) => _isMoreTop(a, b) ? a : b) ??
        _drop(a, b, _subtypes.isBottom, (a, b) => _isMoreBottom(a, b) ? b : a);
    if (special != null) return special;
    final kindA = _types.kind(a), kindB = _types.kind(b);
    if (kindA == .promoted) return _upOfVariable(a, b, isFirst: true);
    if (kindB == .promoted) return _upOfVariable(b, a, isFirst: false);
    if (_subtypes.isNull(a)) return _types.nullable(b);
    if (_subtypes.isNull(b)) return _types.nullable(a);
    final object = _pick(
      a,
      b,
      _subtypes.isObjectType,
      (a, b) => _isMoreTop(a, b) ? a : b,
    );
    if (object != null) {
      final other = object == a ? b : a;
      return _subtypes.isObject(other) ? object : _types.nullable(object);
    }
    if (kindA == .nullable || kindB == .nullable) {
      return _types.nullable(up(_withoutQuestion(a), _withoutQuestion(b)));
    }
    if (kindA == .variable) return _upOfVariable(a, b, isFirst: true);
    if (kindB == .variable) return _upOfVariable(b, a, isFirst: false);
    if (kindA == .function || kindB == .function) {
      if (kindA == kindB) {
        return _functions(a, b, isUp: true) ?? _function;
      }
      return _upOfSpecial(a, b, .function, _function);
    }
    if (kindA == .record || kindB == .record) {
      if (kindA == kindB) return _records(a, b, up) ?? _record;
      return _upOfSpecial(a, b, .record, _record);
    }
    if (kindA == .futureOr || kindB == .futureOr) {
      return _types.futureOr(up(_awaited(a, kindB), _awaited(b, kindA)));
    }
    return _upOfInterfaces(a, b);
  }

  /// The one of [a] and [b] that [test] is not true of, what [both] says if it
  /// is true of both, and null if of none.
  static TypeId? _drop(
    TypeId a,
    TypeId b,
    bool Function(TypeId) test,
    TypeId Function(TypeId a, TypeId b) both,
  ) => test(a)
      ? test(b)
            ? both(a, b)
            : b
      : test(b)
      ? a
      : null;

  /// The one of [a] and [b] that [test] is true of, what [both] says if it is
  /// true of both, and null if of none.
  static TypeId? _pick(
    TypeId a,
    TypeId b,
    bool Function(TypeId) test,
    TypeId Function(TypeId a, TypeId b) both,
  ) {
    final isA = test(a), isB = test(b);
    if (isA && isB) return both(a, b);
    return isA
        ? a
        : isB
        ? b
        : null;
  }

  TypeId _withoutQuestion(TypeId type) =>
      _types.kind(type) == .nullable ? _types.partOf(type) : type;

  /// What is in the `FutureOr` [type], or in the future if the other type has
  /// the kind [other] of a `FutureOr`.
  TypeId _awaited(TypeId type, TypeKind other) {
    if (_types.kind(type) == .futureOr) return _types.partOf(type);
    final isFuture =
        other == .futureOr &&
        _types.kind(type) == .interface &&
        _types.classOf(type) == _classes.future;
    return isFuture ? _types.typeAt(type, 0) : type;
  }

  TypeId _upOfVariable(TypeId a, TypeId b, {required bool isFirst}) {
    final id = _types.variableOf(a), variable = _types.variable(id);
    if (_isBelow(variable, b)) return b;
    if (_isBelow(b, variable)) return variable;
    final known = _types.kind(a) == .promoted
        ? _types.promotionOf(a)
        : _types.boundOf(id);
    final bound = _closures.greatestWithout(known, id, 1);
    return isFirst ? up(bound, b) : up(b, bound);
  }

  /// The upper bound of a function or a record, which has the [kind], and
  /// another type. The class [above] is that of all of them.
  TypeId _upOfSpecial(TypeId a, TypeId b, TypeKind kind, TypeId above) {
    if (a == above || b == above) return above;
    return _types.kind(a) == kind ? up(_object, b) : up(a, _object);
  }

  TypeId _upOfInterfaces(TypeId a, TypeId b) {
    if (_isBelow(a, b)) return b;
    if (_isBelow(b, a)) return a;
    final type = _types.classOf(a);
    if (type == _types.classOf(b)) {
      return _types.interface(type, [
        for (var i = 0; i < _types.count(a); i++)
          up(_types.typeAt(a, i), _types.typeAt(b, i)),
      ]);
    }
    return _shared(a, b);
  }

  /// The farthest type from `Object` that is above both and is alone at that
  /// distance.
  TypeId _shared(TypeId a, TypeId b) {
    var best = TypeId.none, bestDepth = -1;
    final depths = <int, int>{};
    final shared = <(TypeId, int)>[];
    final type = _types.classOf(a);
    for (final above in [
      type,
      for (final next in _classes.supertypesOf(type)) _types.classOf(next),
    ]) {
      final own = _classes.supertypeOf(a, above);
      if (own != _classes.supertypeOf(b, above)) continue;
      final depth = _classes.depthOf(above);
      shared.add((own, depth));
      depths[depth] = (depths[depth] ?? 0) + 1;
    }
    for (final (type, depth) in shared) {
      if (depth > bestDepth && depths[depth] == 1) {
        best = type;
        bestDepth = depth;
      }
    }
    if (best != TypeId.none) return best;
    final isObject = _classes.isObject(a) && _classes.isObject(b);
    return isObject ? _object : _types.nullable(_object);
  }

  // Lower bounds.

  TypeId down(TypeId a, TypeId b) {
    if (a == b || b == TypeId.unknown) return a;
    if (a == TypeId.unknown) return b;
    final isTopA = _subtypes.isTop(a), isTopB = _subtypes.isTop(b);
    if (isTopA && isTopB) return _isMoreTop(b, a) ? a : b;
    if (isTopA) return b;
    if (isTopB) return a;
    final special = _pick(
      a,
      b,
      _subtypes.isBottom,
      (a, b) => _isMoreBottom(a, b) ? a : b,
    );
    if (special != null) return special;
    if (_subtypes.isNull(a) && _subtypes.isNull(b)) {
      return _isMoreBottom(a, b) ? a : b;
    }
    if (a == TypeId.nullType || b == TypeId.nullType) {
      final other = a == TypeId.nullType ? b : a;
      return _subtypes.isNullable(other) ? TypeId.nullType : TypeId.never;
    }
    if (_subtypes.isObjectType(a)) {
      final isLess = _subtypes.isObjectType(b) && _isMoreTop(b, a);
      return isLess ? a : _downOfObject(b);
    }
    if (_subtypes.isObjectType(b)) return _downOfObject(a);
    final kindA = _types.kind(a), kindB = _types.kind(b);
    if (kindA == .nullable || kindB == .nullable) {
      final part = down(_withoutQuestion(a), _withoutQuestion(b));
      return kindA == kindB ? _types.nullable(part) : part;
    }
    if (kindA == .function && kindB == .function) {
      return _functions(a, b, isUp: false) ?? TypeId.never;
    }
    if (kindA == .record && kindB == .record) {
      return _records(a, b, down) ?? TypeId.never;
    }
    if (_isUnder(a, b)) return a;
    if (_isUnder(b, a)) return b;
    if (kindA == .futureOr || kindB == .futureOr) {
      final part = down(_awaited(a, kindB), _awaited(b, kindA));
      if (kindA == kindB) return _types.futureOr(part);
      final other = kindA == .futureOr ? b : a;
      final isFuture = _awaited(other, .futureOr) != other;
      return isFuture ? _types.interface(_classes.future, [part]) : part;
    }
    return TypeId.never;
  }

  TypeId _downOfObject(TypeId type) {
    if (_subtypes.isObject(type)) return type;
    final part = _subtypes.nonNull(type);
    return _subtypes.isObject(part) ? part : TypeId.never;
  }

  // Both.

  TypeId? _records(TypeId a, TypeId b, TypeId Function(TypeId, TypeId) of) {
    final positional = _types.positionalFields(a);
    final named = _types.namedFields(a);
    if (positional != _types.positionalFields(b) ||
        named != _types.namedFields(b)) {
      return null;
    }
    for (var i = 0; i < named; i++) {
      if (_types.namedField(a, i).name != _types.namedField(b, i).name) {
        return null;
      }
    }
    return _types.record(
      [
        for (var i = 0; i < positional; i++)
          of(_types.typeAt(a, i), _types.typeAt(b, i)),
      ],
      [
        for (var i = 0; i < named; i++)
          _types
              .namedField(a, i)
              .withType(
                of(_types.namedField(a, i).type, _types.namedField(b, i).type),
              ),
      ],
    );
  }

  /// The bound of two function types, or null if they are too different.
  TypeId? _functions(TypeId a, TypeId b, {required bool isUp}) {
    var own = _types.shapeOf(a), other = _types.shapeOf(b);
    final count = own.variableCount;
    if (count != other.variableCount) return null;
    if (count == 0) return _plainFunctions(own, other, isUp: isUp);
    final (first, variables) = _types.openFunction(a);
    for (var i = 0; i < count; i++) {
      final bound = _types.open(other.bound(i), variables);
      final wanted = _types.boundOf(VariableId(first.index + i));
      if (!_subtypes.areEqual(bound, wanted)) return null;
    }
    own = _types.shapeOf(_types.instantiate(a, variables));
    other = _types.shapeOf(_types.instantiate(b, variables));
    final type = _plainFunctions(own, other, isUp: isUp);
    return type == null ? null : _types.generalize(type, first, count);
  }

  TypeId? _plainFunctions(
    FunctionShape a,
    FunctionShape b, {
    required bool isUp,
  }) {
    final counts = (a.positionalCount, b.positionalCount);
    final least = min(counts.$1, counts.$2), most = max(counts.$1, counts.$2);
    final hasNamed = a.namedCount > 0 || b.namedCount > 0;
    final isSame = a.required == b.required;
    if (isUp && !isSame || hasNamed && (!isSame || least != most)) return null;
    final named = _named(a, b, isUp: isUp);
    if (named == null) return null;
    final parameter = isUp ? down : up;
    return _types.function(
      (isUp ? up : down)(a.result, b.result),
      positional: [
        for (var i = 0; i < least; i++)
          parameter(a.positional(i), b.positional(i)),
        if (!isUp)
          for (var i = least; i < most; i++)
            (i < a.positionalCount ? a : b).positional(i),
      ],
      required: min(min(a.required, b.required), least),
      named: named,
    );
  }

  List<NamedType>? _named(
    FunctionShape a,
    FunctionShape b, {
    required bool isUp,
  }) {
    final named = <NamedType>[];
    for (var i = 0; i < a.namedCount; i++) {
      final own = a.named(i), index = b.indexOf(own.name);
      if (index < 0) {
        if (isUp && own.isRequired) return null;
        if (!isUp) named.add(NamedType(own.name, own.type));
        continue;
      }
      final other = b.named(index);
      named.add(
        NamedType(
          own.name,
          (isUp ? down : up)(own.type, other.type),
          isRequired: isUp
              ? own.isRequired || other.isRequired
              : own.isRequired && other.isRequired,
        ),
      );
    }
    for (var i = 0; i < b.namedCount; i++) {
      final own = b.named(i);
      if (a.indexOf(own.name) >= 0) continue;
      if (isUp && own.isRequired) return null;
      if (!isUp) named.add(NamedType(own.name, own.type));
    }
    return named;
  }

  // Which of two types that are the same to a program is taken.
  // [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/feature-specification.md#L1131-L1172)

  bool _isMoreTop(TypeId a, TypeId b) {
    if (a == TypeId.voidType || b == TypeId.voidType) {
      return a == TypeId.voidType;
    }
    if (a == TypeId.dynamicType || b == TypeId.dynamicType) {
      return a == TypeId.dynamicType;
    }
    if (a == _object || b == _object) return a == _object;
    final isNullableA = _types.kind(a) == .nullable;
    final isNullableB = _types.kind(b) == .nullable;
    if (isNullableA != isNullableB) return isNullableB;
    return _isMoreTop(_types.partOf(a), _types.partOf(b));
  }

  bool _isMoreBottom(TypeId a, TypeId b) {
    if (a == TypeId.never || b == TypeId.never) return a == TypeId.never;
    if (a == TypeId.nullType || b == TypeId.nullType) {
      return a == TypeId.nullType;
    }
    final kindA = _types.kind(a), kindB = _types.kind(b);
    if (kindA == .nullable || kindB == .nullable) {
      if (kindA != kindB) return kindB == .nullable;
      return _isMoreBottom(_types.partOf(a), _types.partOf(b));
    }
    if (kindA != kindB) return kindA == .promoted;
    TypeId known(TypeId type) => kindA == .promoted
        ? _types.promotionOf(type)
        : _types.boundOf(_types.variableOf(type));
    return _isMoreBottom(known(a), known(b));
  }
}
