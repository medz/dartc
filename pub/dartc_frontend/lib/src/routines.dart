part of '../dartc_frontend.dart';

/// What the type parameters in some source text stand for, and the library
/// that its private names belong to.
sealed class _Scope(
  final List<TypeParameterElement> parameters,
  final List<DartType> types,
  final LibraryElement library,
) {
  Model get model => library.model;
  late final _own = model.bindings.of(parameters, types);
  late final _shared = model.bindings.of(
    parameters,
    ownTypes(parameters, shapesOf(parameters, types)),
  );

  /// The run-time type that [type] stands for here. A narrowed type parameter
  /// gives the narrower type.
  DartType resolve(DartType type) => _own.resolve(type);

  /// As [resolve] for all types that have the same code as these.
  DartType resolveShared(DartType type) => _shared.resolve(type);
}

/// The body of a class, for what no function encloses.
final class _ClassScope(InterfaceType type) extends _Scope {
  this
    : super(
        type.element.typeParameters,
        type.typeArguments,
        type.element.library,
      );
}

/// A function with the types that its type parameters stand for: those of
/// the class or function around it first, then its own.
///
/// A generative constructor gives a new object. Its [isBody] part is a
/// function of its own, which runs on that object.
///
/// A member of a mixin is a function for each time that a class applies it,
/// the [nth] of them. The getter and setter of a late field are functions for
/// each [place] where objects have it, as the fields of the superclass, which
/// come first, differ between the classes that apply a mixin.
///
/// A constructor without types is a generic function of them, or of the type
/// parameters of the [alias] that named the class in another way. That alias
/// has a function of its own, so what comes from it equals no other.
///
/// A class that has it [inherited] can make parameters covariant that are not
/// where it is declared. Every call checks what it gives then.
///
/// A [isForwarder] tells noSuchMethod of its call, whatever code the [element]
/// has in a class that this one only implements.
///
/// Its code depends on the [shape] of the types alone, and so do its name and
/// what is equal to it.
/// [Tearing off constructors from type aliases](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.15/constructor-tearoffs/feature-specification.md#L98-L229)
final class _Routine(
  final ExecutableElement element,
  List<DartType> types, {
  final bool isBody = false,
  final TypeAliasElement? alias,
  final int nth = 0,
  final _Field? place,
  final bool isForwarder = false,

  /// The type of a function object of this, if the class of the receiver makes
  /// more parameters covariant than the one that declares it.
  final FunctionType? inherited,
}) extends _Scope {
  this : super(_parametersOf(element), types, element.library);

  static final _parameters = Expando<List<TypeParameterElement>>();

  static List<TypeParameterElement> _parametersOf(Element e) =>
      _parameters[e] ??= _allParametersOf(e);

  static List<TypeParameterElement> _allParametersOf(Element e) => [
    if (e is LocalFunctionElement)
      ..._parametersOf(e.owner)
    else if (e.enclosingElement case final InstanceElement owner
        when e is ConstructorElement || !_isStatic(e))
      ...owner.typeParameters,
    if (e is ExecutableElement) ...e.typeParameters,
  ];

  static bool _isStatic(Element e) => switch (e) {
    ExecutableElement(:final isStatic) ||
    FieldElement(:final isStatic) => isStatic,
    _ => true,
  };

  late final List<DartType> shape = shapesOf(parameters, types);

  /// This as its shared code sees it.
  late final _Routine canonical =
      shape.contains(model.someType) || shape.contains(model.anyType)
      ? of(ownTypes(parameters, shape))
      : this;

  /// The code that a function object of this has, whatever is known of the
  /// receiver.
  _Routine get closurized => element.enclosingElement is MixinElement
      ? of(ownTypes(parameters, boundShapesOf(parameters, types)))
      : this;

  /// The same code for other [types] of the same shape.
  _Routine of(List<DartType> types) => _Routine(
    element,
    types,
    isBody: isBody,
    alias: alias,
    nth: nth,
    place: place,
    isForwarder: isForwarder,
    inherited: inherited,
  );

  /// The type parameters that nothing stands for yet.
  List<TypeParameterElement> get ownParameters => switch (alias) {
    TypeAliasElement(:final typeParameters) when types.isEmpty =>
      typeParameters,
    _ => parameters.sublist(types.length),
  };

  /// This where [arguments] stand for the [ownParameters].
  _Routine instantiate(List<DartType> arguments) => arguments.isEmpty
      ? this
      : _Routine(
          element,
          switch (alias) {
            TypeAliasElement(:final typeParameters, :final aliasedType) => [
              for (final t in (aliasedType as InterfaceType).typeArguments)
                substitute(t, typeParameters, arguments).normal,
            ],
            null => [...types, ...arguments],
          },
          alias: alias,
          nth: nth,
          isForwarder: isForwarder,
          inherited: inherited,
        );

  bool get hasReceiver =>
      isBody || element is! ConstructorElement && _hasReceiver(element);

  /// How many arguments precede those of the parameters.
  int get offset => hasReceiver || element is LocalFunctionElement ? 1 : 0;

  DartType get returnType => resolve(element.returnType);

  DartType typeOf(FormalParameterElement parameter) => resolve(parameter.taken);

  _Routine get body => _Routine(element, types, isBody: true);

  late final Declaration declaration = _named();

  Declaration _named() {
    final id = declarationOf(element);
    final arguments = shape.isEmpty
        ? ''
        : '[${shape.map((t) => t.key).join(',')}]';
    final time = nth == 0 ? '' : '.$nth';
    final at = place == null ? '' : '@${place!.slot}';
    final part = isBody
        ? '.body'
        : isForwarder
        ? '.forwarder'
        : '';
    return arguments.isEmpty && time.isEmpty && at.isEmpty && part.isEmpty
        ? id
        : Declaration(
            library: id.library,
            name: '${id.name}$arguments$time$at$part',
          );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _Routine &&
          other.element == element &&
          other.isBody == isBody &&
          other.isForwarder == isForwarder &&
          other.alias == alias &&
          other.nth == nth &&
          other.place?.slot == place?.slot &&
          other.shape.length == shape.length &&
          other.shape.indexed.every((t) => t.$2 == shape[t.$1]);

  @override
  late final int hashCode = Object.hash(element, isBody, Object.hashAll(shape));

  List<_Kind?>? limits;
}
