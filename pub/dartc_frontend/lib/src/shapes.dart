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

/// What the code for the argument [type] of [parameter] depends on. A class
/// that applies a mixin has its members, each as if it were declared there. So
/// their code keeps what the source says of the arguments.
/// [Mixin application](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L6112-L6130)
DartType _shape(TypeParameterElement parameter, DartType type) =>
    _isExact(type) ||
        (parameter._isLayout || parameter.enclosingElement is MixinElement) &&
            !_isOpen(type)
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
InterfaceType _objectShape(InterfaceType type) => _withArguments(
  type,
  _shapes(type.element.typeParameters, type.typeArguments),
);

/// What [types] tell of the arguments of shared code: each closed type, unless
/// a record of it has more words there than here.
List<DartType?> _knownOf(List<DartType> types) => [
  for (final t in types)
    _isOpen(t) || t is RecordType && !_isExact(t) ? null : t,
];

extension on LibraryMir {
  TypeSystem get _system => units.first.declaredFragment!.element.typeSystem;
  TypeProvider get _provider =>
      units.first.declaredFragment!.element.typeProvider;

  /// The static type [type] as far as shapes tell. The shape of every object
  /// that has [type] is a subtype of it.
  InterfaceType _staticShape(InterfaceType type) {
    final parameters = type.element.typeParameters;
    return type.element.instantiate(
      typeArguments: [
        for (final (i, t) in type.typeArguments.indexed)
          if (_shape(parameters[i], t) != someType)
            t
          else if (_admitsScalars(t))
            _provider.objectQuestionType
          else if (_system.isNullable(t))
            _system.leastUpperBound(someType, _provider.nullType)
          else
            someType,
      ],
      nullabilitySuffix: type.nullabilitySuffix,
    );
  }

  /// Whether a type with code of its own can be a subtype of [type].
  bool _admitsScalars(DartType type) {
    type = _closureOf(type);
    if (type is RecordType) return true;
    if (type is InterfaceType && type.isDartAsyncFutureOr) {
      return _admitsScalars(type.typeArguments.single);
    }
    return [
      _provider.intType,
      _provider.doubleType,
      _provider.boolType,
      _provider.recordType,
    ].any((t) => _system.isSubtypeOf(t, type));
  }

  /// The least closed type that every instance of [type] has.
  DartType _closureOf(DartType type) =>
      _isOpen(type) ? closureOf(type, variablesOf(type), _system) : type;

  /// Whether some instance of the function type [a] can have the type [b]. No
  /// type that a variable stands for is below one with code of its own.
  bool _canBe(DartType a, DartType b) {
    if ((a, b)
        case (
          FunctionType(returnType: TypeParameterType()),
          FunctionType(:final returnType),
        )
        when _isExact(returnType)) {
      return false;
    }
    return _system.isSubtypeOf(
      _isOpen(a) ? leastOf(a, variablesOf(a), _system) : a,
      _closureOf(b),
    );
  }
}
