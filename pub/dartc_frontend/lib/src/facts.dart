part of '../dartc_frontend.dart';

/// What is known of a type. Types that are the same have the same object here,
/// so what follows from a type is worked out once.
final class _Facts(
  final DartType type,
  final _Types _types,
  final int _hash,

  /// Its number among all types.
  final int id,
) {
  late final bool isOpen = _namesVariable(type, const {});
  late final String key = _keyOf(type, const []);
  late final DartType closure = isOpen
      ? _types.shared(closureOf(type, variablesOf(type), _types.system))
      : type;

  /// The greatest type that every instance has.
  late final DartType least = isOpen
      ? _types.shared(leastOf(type, variablesOf(type), _types.system))
      : type;
  late final InterfaceType objectShape = _types.shared(
    _madeObjectShape(type as InterfaceType),
  );
  late final InterfaceType staticShape = _types.shared(
    _madeStaticShape(type as InterfaceType),
  );
}

/// The types of one analysis.
final class _Types._(final TypeSystem system) {
  static _Types of(TypeSystem system) =>
      factsOfSystem(system, () => _Types._(system)) as _Types;

  final _all = HashSet<_Facts>(equals: _isSame, hashCode: (f) => f._hash);
  final _bindings = HashSet<_Binding>(
    equals: _Binding._isSame,
    hashCode: (b) => b._hash,
  );

  final _subtypes = _Pairs();

  /// What [_hasShape] and [_hasShapes] tell.
  final shapes = _Pairs(), staticShapes = _Pairs();

  _Facts at(DartType type) {
    if (factsOf(type) case final _Facts known
        when identical(known._types, this)) {
      return known;
    }
    final probe = _Facts(type, this, _hashOf(type), _all.length);
    final known = _all.lookup(probe);
    if (known == null) _all.add(probe);
    final facts = known ?? probe;
    // This one outlives the analysis, and must not keep it.
    if (!identical(type, someType)) setFacts(type, facts);
    return facts;
  }

  /// The one object for all types that are the same as [type].
  T shared<T extends DartType>(T type) => at(type).type as T;

  bool isSubtype(DartType a, DartType b) {
    final own = at(a), wide = at(b);
    return identical(own, wide) ||
        _subtypes.of(own, wide, () => system.isSubtypeOf(a, b));
  }

  _Binding binding(
    List<TypeParameterElement> parameters,
    List<DartType> types,
  ) {
    final facts = [for (final t in types) at(t)];
    final probe = _Binding(
      this,
      parameters,
      types,
      facts,
      Object.hashAll([
        for (final f in facts) f.id,
        if (parameters.isNotEmpty) identityHashCode(parameters.first),
      ]),
    );
    final known = _bindings.lookup(probe);
    if (known == null) _bindings.add(probe);
    return known ?? probe;
  }

  int _hashOf(DartType type) => switch (type) {
    InterfaceType(:final element, :final typeArguments) => Object.hash(
      element,
      type.nullabilitySuffix,
      Object.hashAll([for (final t in typeArguments) at(t).id]),
    ),
    RecordType(:final positionalFields, :final namedFields) => Object.hash(
      type.nullabilitySuffix,
      Object.hashAll([
        for (final f in positionalFields) at(f.type).id,
        for (final f in namedFields) at(f.type).id,
      ]),
    ),
    FunctionType(typeParameters: [], :final formalParameters) => Object.hash(
      type.nullabilitySuffix,
      at(type.returnType).id,
      Object.hashAll([for (final p in formalParameters) at(p.type).id]),
    ),
    FunctionType(:final typeParameters, :final formalParameters) => Object.hash(
      type.nullabilitySuffix,
      typeParameters.length,
      formalParameters.length,
    ),
    TypeParameterType(:final element) => Object.hash(
      element,
      type.nullabilitySuffix,
      narrowed(type) == null,
    ),
    _ => type.hashCode,
  };

  static bool _isSame(_Facts a, _Facts b) {
    final x = a.type, y = b.type;
    if (a._hash != b._hash) return false;
    if (x is InterfaceType && y is InterfaceType) {
      final types = a._types, others = y.typeArguments;
      return identical(x.element, y.element) &&
          x.nullabilitySuffix == y.nullabilitySuffix &&
          x.typeArguments.indexed.every(
            (t) => identical(types.at(t.$2), types.at(others[t.$1])),
          );
    }
    return x == y;
  }
}

/// The answers to a question about two types.
final class _Pairs() {
  /// Each answer above the numbers of the two types, or 0 where a place is
  /// free. The length is a power of two.
  var _table = Int64List(1 << 10);
  int _count = 0;

  bool of(_Facts a, _Facts b, bool Function() ask) {
    final pair = a.id << 31 | b.id;
    final known = _table[_placeOf(pair)];
    if (known != 0) return known >> 62 == 1;
    final answer = ask();
    // What was asked in between can have filled the place.
    if (++_count * 2 > _table.length) {
      final old = _table;
      _table = Int64List(old.length * 2);
      for (final known in old) {
        if (known != 0) _table[_placeOf(known & _pair)] = known;
      }
    }
    _table[_placeOf(pair)] = pair | (answer ? 1 << 62 : 1 << 63);
    return answer;
  }

  static const _pair = (1 << 62) - 1;

  int _placeOf(int pair) {
    final mask = _table.length - 1;
    var at = pair * 0x9e3779b97f4a7c15 >>> 32 & mask;
    while (_table[at] != 0 && _table[at] & _pair != pair) {
      at = at + 1 & mask;
    }
    return at;
  }
}

/// What the type parameters of some source text stand for.
final class _Binding(
  final _Types _all,
  final List<TypeParameterElement> _parameters,
  final List<DartType> _types,
  final List<_Facts> _facts,
  final int _hash,
) {
  late final _substitute = substitution(
    _parameters.sublist(0, _types.length),
    _types,
  );
  final _resolved = <_Facts, DartType>{};

  static bool _isSame(_Binding a, _Binding b) {
    if (a._hash != b._hash || a._facts.length != b._facts.length) return false;
    for (var i = 0; i < a._facts.length; i++) {
      if (!identical(a._facts[i], b._facts[i]) ||
          !identical(a._parameters[i], b._parameters[i])) {
        return false;
      }
    }
    return true;
  }

  DartType resolve(DartType type) =>
      _resolved[_all.at(type)] ??= _all.shared(_resolve(type));

  DartType _resolve(DartType type) {
    final result = normalize(_substitute(type), _all.system);
    if (narrowed(type) case final bound?) {
      final other = resolve(bound);
      if (!_all.isSubtype(result, other)) return other;
    }
    return result;
  }
}

extension on TypeSystem {
  bool isBelow(DartType a, DartType b) => _Types.of(this).isSubtype(a, b);
}
