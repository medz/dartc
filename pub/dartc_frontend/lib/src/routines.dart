part of '../dartc_frontend.dart';

/// What the type parameters in some source text stand for, and the library
/// that its private names belong to.
sealed class _Scope(
  final List<TypeParameterElement> parameters,
  final List<DartType> types,
  final LibraryElement library,
) {
  late final _all = _Types.of(library.typeSystem);
  late final _own = _all.binding(parameters, types);
  late final _shared = _all.binding(parameters, _ownTypes(parameters, types));

  /// The run-time type that [type] stands for here. A narrowed type parameter
  /// gives the narrower type.
  DartType resolve(DartType type) => _resolved(type, _own);

  /// As [resolve] for all types that have the same code as these.
  DartType resolveShared(DartType type) => _resolved(type, _shared);

  DartType _resolved(DartType type, _Binding own) => own.resolve(type);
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
/// Its code depends on the [shape] of the types alone, and so do its name and
/// what is equal to it.
/// [Tearing off constructors from type aliases](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.15/constructor-tearoffs/feature-specification.md#L98-L229)
final class _Routine(
  final ExecutableElement element,
  List<DartType> types, {
  final bool isBody = false,
  final TypeAliasElement? alias,
  final int nth = 0,
  final _Field? place,
}) extends _Scope {
  this : super(_parametersOf(element), types, element.library);

  static final _parameters = Expando<List<TypeParameterElement>>();

  static List<TypeParameterElement> _parametersOf(Element e) =>
      _parameters[e] ??= _allParametersOf(e);

  static List<TypeParameterElement> _allParametersOf(Element e) => [
    if (e is LocalFunctionElement)
      ..._parametersOf(_localOwner(e))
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

  late final List<DartType> shape = _shapes(parameters, types);

  /// This as its shared code sees it.
  late final _Routine canonical = shape.contains(someType)
      ? of(_ownTypes(parameters, types))
      : this;

  /// The same code for other [types] of the same shape.
  _Routine of(List<DartType> types) => _Routine(
    element,
    types,
    isBody: isBody,
    alias: alias,
    nth: nth,
    place: place,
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
                normalize(
                  substitute(t, typeParameters, arguments),
                  library.typeSystem,
                ),
            ],
            null => [...types, ...arguments],
          },
          alias: alias,
          nth: nth,
        );

  bool get hasReceiver =>
      isBody || element is! ConstructorElement && _hasReceiver(element);

  /// How many arguments precede those of the parameters.
  int get offset => hasReceiver || element is LocalFunctionElement ? 1 : 0;

  DartType get returnType => resolve(element.returnType);

  DartType typeOf(FormalParameterElement parameter) => resolve(parameter.type);

  _Routine get body => _Routine(element, types, isBody: true);

  late final Declaration declaration = _named();

  Declaration _named() {
    final id = declarationOf(element);
    final arguments = shape.isEmpty ? '' : '[${shape.map(_typeKey).join(',')}]';
    final time = nth == 0 ? '' : '.$nth';
    final at = place == null ? '' : '@${place!.slot}';
    return arguments.isEmpty && time.isEmpty && at.isEmpty && !isBody
        ? id
        : Declaration(
            library: id.library,
            name: '${id.name}$arguments$time$at${isBody ? '.body' : ''}',
          );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _Routine &&
          other.element == element &&
          other.isBody == isBody &&
          other.alias == alias &&
          other.nth == nth &&
          other.place?.slot == place?.slot &&
          other.shape.length == shape.length &&
          other.shape.indexed.every((t) => t.$2 == shape[t.$1]);

  @override
  late final int hashCode = Object.hash(element, isBody, Object.hashAll(shape));

  List<_Kind?>? limits;
}

/// A name that no other type has, whichever library declares its parts. The
/// type parameters of a function type count from the last of [bound], the
/// innermost, because their own names do not tell types apart. So a type with no
/// others has one name, whatever is around it.
/// [Function types](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L2695-L2706)
String _typeKey(DartType type, [List<TypeParameterElement> bound = const []]) =>
    switch (factsOf(type)) {
      final _Facts facts when bound.isEmpty || !facts.isOpen => facts.key,
      _ => _keyOf(type, bound),
    };

String _keyOf(DartType type, List<TypeParameterElement> bound) {
  final suffix = type.nullabilitySuffix == .none ? '' : '?';
  String list(Iterable<DartType> types) =>
      types.map((t) => _typeKey(t, bound)).join(',');
  return switch (type) {
    InterfaceType(:final element, :final typeArguments) =>
      '${element.name}${element.library.isInSdk ? '' : '@${element.library.uri}'}'
          '${typeArguments.isEmpty ? '' : '<${list(typeArguments)}>'}$suffix',
    RecordType(:final positionalFields, :final namedFields) =>
      '(${list(positionalFields.map((f) => f.type))};'
          '${namedFields.map((f) => '${f.name}:${_typeKey(f.type, bound)}').join(',')}'
          ')$suffix',
    FunctionType() => '${_functionKey(type, bound)}$suffix',
    TypeParameterType(:final element) when bound.contains(element) =>
      '${bound.length - 1 - bound.lastIndexOf(element)}$suffix',
    _ => type.getDisplayString(),
  };
}

String _functionKey(FunctionType type, List<TypeParameterElement> outer) {
  final bound = [...outer, ...type.typeParameters];
  final bounds = type.typeParameters.map(
    (p) => switch (p.bound) {
      final limit? => _typeKey(limit, bound),
      null => 'Object?',
    },
  );
  final parameters = type.formalParameters.map(
    (p) => [
      if (p.isNamed) p.name,
      if (p.isRequired) '!',
      _typeKey(p.type, bound),
    ].join(' '),
  );
  return '${_typeKey(type.returnType, bound)} Function'
      '<${bounds.join(',')}>(${parameters.join(',')})';
}

/// Whether [type] names a type parameter that no function type in it binds.
bool _isOpen(DartType type, [Set<TypeParameterElement> bound = const {}]) =>
    switch (factsOf(type)) {
      _Facts(isOpen: false) => false,
      _Facts() when bound.isEmpty => true,
      _ => _namesVariable(type, bound),
    };

bool _namesVariable(DartType type, Set<TypeParameterElement> bound) =>
    switch (type) {
      TypeParameterType(:final element) =>
        element != someType.element && !bound.contains(element),
      InterfaceType(:final typeArguments) => typeArguments.any(
        (t) => _isOpen(t, bound),
      ),
      RecordType(:final positionalFields, :final namedFields) => [
        ...positionalFields,
        ...namedFields,
      ].any((f) => _isOpen(f.type, bound)),
      FunctionType(
        :final typeParameters,
        :final formalParameters,
        :final returnType,
      ) =>
        () {
          final all = {...bound, ...typeParameters};
          bool isOpenBound(TypeParameterElement p) =>
              p.bound != null && _isOpen(p.bound!, all);
          return typeParameters.any(isOpenBound) ||
              _isOpen(returnType, all) ||
              formalParameters.any((p) => _isOpen(p.type, all));
        }(),
      _ => false,
    };
