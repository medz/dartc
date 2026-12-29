import 'elements.dart';
import 'types.dart';

// Code is shared by all type arguments that a word holds in the same way. An
// argument whose values are scalars, or records of nothing else, has code of
// its own. For all others the shape of a class or function has `someType`,
// and what the arguments really are is known at run time, where code asks.

/// Foreign types tell the layout of memory, and only a compiler knows it.
bool isLayout(TypeParameterElement parameter) => switch (parameter.bound) {
  final InterfaceType own => own.isDartCoreFunction || own.element.isForeign,
  FunctionType() => true,
  _ => false,
};

/// How many values a record has at most that has code of its own. A function that
/// calls itself with a record of its argument would have no end of them.
const _widest = 32;

/// Whether [type] as a type argument has code of its own.
bool isExact(DartType type) => switch (type) {
  NeverType() => true,
  InterfaceType() =>
    type.isDartCoreInt ||
        type.isDartCoreDouble ||
        type.isDartCoreBool ||
        type.isDartCoreNum ||
        type.isDartCoreNull,
  RecordType() =>
    type.model.sharing.keepsRecords &&
        type.width <= _widest &&
        type.fields.every(isExact),
  _ => false,
};

/// What the code for the argument [type] of [parameter] depends on. A class
/// that applies a mixin has its members, each as if it were declared there. So
/// their code keeps what the source says of the arguments.
/// [Mixin application](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L6114-L6132)
DartType shapeOf(TypeParameterElement parameter, DartType type) =>
    isLayout(parameter) && !parameter.isShared && !type.isOpen
    ? type
    : _heldShapeOf(parameter, type);

/// The same for a class, whose objects are held alike whatever layout of memory
/// an argument tells. Shared code that makes one does not know that.
/// [New](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L12406-L12420)
DartType _heldShapeOf(TypeParameterElement parameter, DartType type) =>
    !parameter.isShared && isExact(type) ||
        parameter.owner is MixinElement && !type.isOpen
    ? type
    : _sharedShapeOf(parameter, type);

/// A record can only be one of the values that share code if none has code of
/// its own.
DartType _sharedShapeOf(TypeParameterElement parameter, DartType type) {
  final model = type.model;
  if (type is RecordType &&
      (parameter.isShared && isExact(type) ||
          type.variables.any((v) => v.isAny))) {
    model.sharing.shareRecords();
  }
  return parameter.isShared || type.isAny ? model.anyType : model.someType;
}

List<DartType> shapesOf(
  List<TypeParameterElement> parameters,
  List<DartType> types,
) => [for (final (i, t) in types.indexed) shapeOf(parameters[i], t)];

/// The types of a [shape] as shared code sees them. One without code of its own
/// goes by the name of its parameter.
List<DartType> ownTypes(
  List<TypeParameterElement> parameters,
  List<DartType> shape,
) => [
  for (final (i, t) in shape.indexed)
    switch (t) {
      DartType(isSome: true) => parameters[i].own.type,
      DartType(isAny: true) => parameters[i].own.any.type,
      _ => t,
    },
];

InterfaceType withArguments(InterfaceType type, List<DartType> arguments) =>
    type.element.instantiate(arguments);

/// The type of the objects of a class, whose arguments have shapes.
InterfaceType objectShapeOf(InterfaceType type) => withArguments(type, [
  for (final (i, t) in type.typeArguments.indexed)
    _heldShapeOf(type.element.typeParameters[i], t),
]);

/// The shape that the objects whose class has the members of [type] have as
/// one. The code of a mixin knows more than those tell.
InterfaceType receiverShapeOf(InterfaceType type) => withArguments(type, [
  for (final t in type.typeArguments) isExact(t) ? t : t.model.someType,
]);

/// The shape of a method that a function object binds. The code of a mixin for
/// one argument and that for all would be two functions, but all closurizations
/// of a method on one object are equal. A layout of memory has only the first.
/// [Instance methods](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L15315-L15326)
List<DartType> boundShapesOf(
  List<TypeParameterElement> parameters,
  List<DartType> types,
) => [
  for (final (i, t) in types.indexed)
    if (parameters[i] case final p
        when p.owner is MixinElement && !isLayout(p) && !isExact(t))
      _sharedShapeOf(p, t)
    else
      shapeOf(parameters[i], t),
];

/// What [types] tell of the arguments of shared code: each closed type, unless
/// a record of it has more words there than here.
List<DartType?> knownOf(List<DartType> types) => [
  for (final t in types) t.isOpen || t is RecordType && !isExact(t) ? null : t,
];

/// [type], or null too where [other] has it.
DartType _optionalAs(DartType type, DartType other) =>
    type.model.isNullable(other) ? type.orNull : type;

/// The static type [type] as far as shapes tell. The shape of every object
/// that has [type] is a subtype of it.
InterfaceType staticShapeOf(InterfaceType type) {
  final model = type.model;
  return type.withArguments([
    for (final t in type.typeArguments)
      if (isExact(t))
        t
      else if (t is RecordType)
        _staticFields(t)
      else if (admitsScalars(t))
        model.objectQuestionType
      else
        _optionalAs(admitsLanes(t) ? model.someType : model.otherType, t),
  ]);
}

/// Whether a value of [type], which admits no scalars, can be lanes. A list of
/// those is held in a way of its own. The [type] can itself be of a shape.
bool admitsLanes(DartType type) {
  if (_isOrNull(type, type.model.someType)) return true;
  type = type.closure;
  return type is InterfaceType && type.isDartAsyncFutureOr
      ? admitsLanes(type.typeArguments.single)
      : type.isLanes;
}

/// The record [type] as far as shapes tell. A field whose value has no code of
/// its own can hold any.
DartType _staticFields(RecordType type) {
  final model = type.model;
  DartType shape(DartType t) => switch (t) {
    _ when isExact(t) => t,
    RecordType() => _staticFields(t),
    _ => model.objectQuestionType,
  };
  final result = model.recordType(
    [for (final f in type.positionalFields) shape(f.type)],
    {for (final f in type.namedFields) f.name!: shape(f.type)},
  );
  return _optionalAs(result, type);
}

/// Whether a type with code of its own can be a subtype of [type].
bool admitsScalars(DartType type) {
  final model = type.model;
  type = type.closure;
  if (type is RecordType) return true;
  if (type is InterfaceType && type.isDartAsyncFutureOr) {
    return admitsScalars(type.typeArguments.single);
  }
  return [
    model.intType,
    model.doubleType,
    model.boolType,
    model.recordClass,
  ].any((t) => model.isSubtypeOf(t, type));
}

/// Whether an object with the shape [own] can have a type with the shape
/// [wide].
bool hasShape(InterfaceType own, InterfaceType wide) =>
    own.model.shapes.of(own, wide, () => _fits(own, wide));

/// Whether [type] is [one], which null may have too.
bool _isOrNull(DartType type, DartType one) =>
    type == one || type == one.orNull;

bool _fits(InterfaceType own, InterfaceType wide) =>
    switch (own.asInstanceOf(wide.element)) {
      null => false,
      final base => _isCovered(base, [
        for (final t in base.typeArguments) isExact(t) ? t : t.model.otherType,
      ], wide),
    };

/// Whether an object with the shape [own] runs the code that a class has for
/// [shape]. An argument with code of its own is the same in both.
bool hasOwnShape(InterfaceType own, InterfaceType shape) =>
    hasShape(own, shape) &&
    own.asInstanceOf(shape.element)!.typeArguments.indexed.every((t) {
      final (at, argument) = t;
      final limit = shape.typeArguments[at];
      return argument == limit || !isExact(argument) && !isExact(limit);
    });

/// Whether [wide] has every shape that the static type [own] has.
bool hasShapes(InterfaceType own, InterfaceType wide) =>
    own.model.staticShapes.of(own, wide, () => _fitsAll(own, wide));

bool _fitsAll(InterfaceType own, InterfaceType wide) =>
    switch (own.asInstanceOf(wide.element)) {
      null => false,
      final base => _isCovered(base, base.staticShape.typeArguments, wide),
    };

/// Whether [wide] admits [own], whose arguments static types see as [seen]. The
/// receiver of a mixin's code is [wide] too, and tells what they are.
bool _isCovered(InterfaceType own, List<DartType> seen, InterfaceType wide) {
  final model = own.model;
  return seen.indexed.every((t) {
    final (at, argument) = t;
    final limit = wide.typeArguments[at];
    if (own.typeArguments[at].isLanes && _isOrNull(limit, model.otherType)) {
      return false;
    }
    // A record with a reference in it is one of the values that share code.
    return model.isSubtypeOf(own.typeArguments[at], limit) ||
        model.isSubtypeOf(argument, limit) ||
        limit is RecordType &&
            !isExact(limit) &&
            model.isSubtypeOf(argument, _optionalAs(model.someType, limit));
  });
}

/// Tells of a function type whether some instance of it can have [type]. No
/// type that a variable of a scope around the function stands for is below one
/// with code of its own.
bool Function(DartType own) instancesOf(DartType type) {
  final model = type.model, wide = type.closure;
  final isScalar = type is FunctionType && isExact(type.returnType);
  bool returnsOpen(DartType own) => switch (own) {
    FunctionType(
      returnType: TypeParameterType(:final element),
      :final typeParameters,
    ) =>
      !element.isAny && !typeParameters.contains(element),
    _ => false,
  };
  return (own) =>
      !(isScalar && returnsOpen(own)) && model.isSubtypeOf(own.least, wide);
}
