part of '../dartc_frontend.dart';

/// Code is shared by all type arguments that a word holds in the same way. An
/// argument whose values are scalars, or records of nothing else, has code of
/// its own. For all others the shape of a class or function has [someType],
/// and what the arguments really are is known at run time, where code asks.
extension on TypeParameterElement {
  DartType get type => instantiate(nullabilitySuffix: .none);

  /// Foreign types tell the layout of memory, and only a compiler knows it.
  bool get _isLayout => switch (bound) {
    InterfaceType(:final element) && final own =>
      own.isDartCoreFunction || _isForeign(element),
    FunctionType() => true,
    _ => false,
  };

  /// This parameter in the instance whose code is built. No source names it,
  /// so to resolve a type twice changes nothing.
  TypeParameterElement get own => _owned[this] ??= _renamed(this, _owned);

  /// This parameter in the object that a test looks at, which can be another
  /// instance of the same class or function.
  TypeParameterElement get held => _held[this] ??= _renamed(this, _held);

  /// This parameter in the object that a call enters. A test of an argument
  /// can compare it with that of another instance.
  TypeParameterElement get entered =>
      _entered[this] ??= _renamed(this, _entered);
}

final _owned = Expando<TypeParameterElement>();
final _held = Expando<TypeParameterElement>();
final _entered = Expando<TypeParameterElement>();

/// A new parameter for [p], whose bound names those that [renamed] has for
/// the parameters beside it.
TypeParameterElement _renamed(
  TypeParameterElement p,
  Expando<TypeParameterElement> renamed,
) {
  final result = renamed[p] = freshVariable(p.name ?? '_');
  if (p.bound case final bound? when p.library != null) {
    final all = variablesOf(bound).toList();
    setBound(
      result,
      substitute(bound, all, [
        for (final q in all) (renamed[q] ??= _renamed(q, renamed)).type,
      ]),
    );
  }
  return result;
}

/// Whether [type] as a type argument has code of its own.
bool _isExact(DartType type) => switch (type) {
  NeverType() => true,
  InterfaceType() =>
    type.isDartCoreInt ||
        type.isDartCoreDouble ||
        type.isDartCoreBool ||
        type.isDartCoreNum ||
        type.isDartCoreNull,
  RecordType() => _fieldTypes(type).every(_isExact),
  _ => false,
};

/// Whether every type that has the argument [type] of [parameter] tells so.
bool _isKept(TypeParameterElement parameter, DartType type) =>
    _isExact(type) || parameter._isLayout && !_isOpen(type);

/// What the code for the argument [type] of [parameter] depends on. A class
/// that applies a mixin has its members, each as if it were declared there. So
/// their code keeps what the source says of the arguments.
/// [Mixin application](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L6112-L6130)
DartType _shape(TypeParameterElement parameter, DartType type) =>
    _isKept(parameter, type) ||
        parameter.enclosingElement is MixinElement && !_isOpen(type)
    ? type
    : someType;

List<DartType> _shapes(
  List<TypeParameterElement> parameters,
  List<DartType> types,
) => [for (final (i, t) in types.indexed) _shape(parameters[i], t)];

/// [types] as shared code sees them. One without code of its own goes by the
/// name of its parameter.
List<DartType> _ownTypes(
  List<TypeParameterElement> parameters,
  List<DartType> types,
) => [
  for (final (i, t) in types.indexed)
    _shape(parameters[i], t) == someType ? parameters[i].own.type : t,
];

InterfaceType _withArguments(InterfaceType type, List<DartType> arguments) =>
    type.element.instantiate(
      typeArguments: arguments,
      nullabilitySuffix: .none,
    );

/// The type of the objects of a class, whose arguments have shapes.
InterfaceType _objectShape(InterfaceType type) =>
    _Types.of(type.element.library.typeSystem).at(type).objectShape;

InterfaceType _madeObjectShape(InterfaceType type) => _withArguments(
  type,
  _shapes(type.element.typeParameters, type.typeArguments),
);

/// The shape that the objects whose class has the members of [type] have as
/// one. The code of a mixin knows more than those tell.
InterfaceType _receiverShape(InterfaceType type) => _withArguments(type, [
  for (final (i, t) in type.typeArguments.indexed)
    _isKept(type.element.typeParameters[i], t) ? t : someType,
]);

/// What [types] tell of the arguments of shared code: each closed type, unless
/// a record of it has more words there than here.
List<DartType?> _knownOf(List<DartType> types) => [
  for (final t in types)
    _isOpen(t) || t is RecordType && !_isExact(t) ? null : t,
];

/// [type], or null too where [other] has it.
DartType _optionalAs(DartType type, DartType other, LibraryElement library) =>
    library.typeSystem.isNullable(other)
    ? library.typeSystem.leastUpperBound(type, library.typeProvider.nullType)
    : type;

/// The static type [type] as far as shapes tell. The shape of every object
/// that has [type] is a subtype of it.
InterfaceType _staticShape(InterfaceType type) =>
    _Types.of(type.element.library.typeSystem).at(type).staticShape;

InterfaceType _madeStaticShape(InterfaceType type) {
  final parameters = type.element.typeParameters,
      library = type.element.library;
  return type.element.instantiate(
    typeArguments: [
      for (final (i, t) in type.typeArguments.indexed)
        if (_isKept(parameters[i], t))
          t
        else if (t is RecordType)
          _staticFields(t, library)
        else if (_admitsScalars(t, library))
          library.typeProvider.objectQuestionType
        else
          _optionalAs(someType, t, library),
    ],
    nullabilitySuffix: type.nullabilitySuffix,
  );
}

/// The record [type] as far as shapes tell. A field whose value has no code of
/// its own can hold any.
DartType _staticFields(RecordType type, LibraryElement library) {
  DartType shape(DartType t) => switch (t) {
    _ when _isExact(t) => t,
    RecordType() => _staticFields(t, library),
    _ => library.typeProvider.objectQuestionType,
  };
  final result = recordType(
    [for (final f in type.positionalFields) shape(f.type)],
    {for (final f in type.namedFields) f.name: shape(f.type)},
  );
  return _optionalAs(result, type, library);
}

/// Whether a type with code of its own can be a subtype of [type].
bool _admitsScalars(DartType type, LibraryElement library) {
  final system = library.typeSystem, provider = library.typeProvider;
  if (_isOpen(type)) type = closureOf(type, variablesOf(type), system);
  if (type is RecordType) return true;
  if (type is InterfaceType && type.isDartAsyncFutureOr) {
    return _admitsScalars(type.typeArguments.single, library);
  }
  return [
    provider.intType,
    provider.doubleType,
    provider.boolType,
    provider.recordType,
  ].any((t) => system.isBelow(t, type));
}

/// Whether an object with the shape [own] can have a type with the shape
/// [wide].
bool _hasShape(InterfaceType own, InterfaceType wide) {
  final types = _Types.of(own.element.library.typeSystem);
  return types.shapes.of(
    types.at(own),
    types.at(wide),
    () => _fitsShape(own, wide),
  );
}

bool _fitsShape(InterfaceType own, InterfaceType wide) =>
    switch (own.asInstanceOf(wide.element)) {
      null => false,
      final base => _isCovered(base, [
        for (final (i, t) in base.typeArguments.indexed)
          _isKept(base.element.typeParameters[i], t) ? t : someType,
      ], wide),
    };

/// Whether an object with the shape [own] runs the code that a class has for
/// [shape]. An argument with code of its own is the same in both.
bool _hasOwnShape(InterfaceType own, InterfaceType shape) =>
    _hasShape(own, shape) &&
    own.asInstanceOf(shape.element)!.typeArguments.indexed.every((t) {
      final (at, argument) = t;
      final limit = shape.typeArguments[at];
      return argument == limit || !_isExact(argument) && !_isExact(limit);
    });

/// Whether [wide] has every shape that the static type [own] has.
bool _hasShapes(InterfaceType own, InterfaceType wide) {
  final types = _Types.of(own.element.library.typeSystem);
  return types.staticShapes.of(
    types.at(own),
    types.at(wide),
    () => _fitsShapes(own, wide),
  );
}

bool _fitsShapes(InterfaceType own, InterfaceType wide) =>
    switch (own.asInstanceOf(wide.element)) {
      null => false,
      final base => _isCovered(base, _staticShape(base).typeArguments, wide),
    };

/// Whether [wide] admits [own], whose arguments static types see as [seen]. The
/// receiver of a mixin's code is [wide] too, and tells what they are.
bool _isCovered(InterfaceType own, List<DartType> seen, InterfaceType wide) {
  final library = own.element.library, system = library.typeSystem;
  return seen.indexed.every((t) {
    final (at, argument) = t;
    final limit = wide.typeArguments[at];
    // A record with a reference in it is one of the values that share code.
    return system.isBelow(own.typeArguments[at], limit) ||
        system.isBelow(argument, limit) ||
        limit is RecordType &&
            !_isExact(limit) &&
            system.isBelow(argument, _optionalAs(someType, limit, library));
  });
}

extension on LibraryMir {
  /// The least closed type that every instance of [type] has.
  DartType _closureOf(DartType type) => _Types.of(_system).at(type).closure;

  /// Tells of a function type whether some instance of it can have [type]. No
  /// type that a variable of a scope around the function stands for is below one
  /// with code of its own.
  bool Function(DartType own) _instancesOf(DartType type) {
    final wide = _closureOf(type);
    final isExact = type is FunctionType && _isExact(type.returnType);
    bool returnsOpen(DartType own) => switch (own) {
      FunctionType(
        returnType: TypeParameterType(:final element),
        :final typeParameters,
      ) =>
        !typeParameters.contains(element),
      _ => false,
    };
    return (own) =>
        !(isExact && returnsOpen(own)) &&
        _system.isSubtypeOf(_types.at(own).least, wide);
  }
}
