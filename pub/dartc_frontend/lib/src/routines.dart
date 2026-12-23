part of '../dartc_frontend.dart';

/// What the type parameters in some source text stand for, and the library
/// that its private names belong to.
sealed class _Scope(
  final List<TypeParameterElement> parameters,
  final List<DartType> types,
  final LibraryElement library,
) {
  /// The run-time type that [type] stands for here. A narrowed type parameter gives the narrower type.
  DartType resolve(DartType type) {
    final own = types.isEmpty
        ? type
        : substitute(type, parameters.sublist(0, types.length), types);
    final result = normalize(own, library.typeSystem);
    if (narrowed(type) case final bound?) {
      final other = resolve(bound);
      if (!library.typeSystem.isSubtypeOf(result, other)) return other;
    }
    return result;
  }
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
/// the [nth] of them.
///
/// A constructor without types is a generic function of them, or of the type
/// parameters of the [alias] that named the class in another way.
/// [Tearing off constructors from type aliases](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.15/constructor-tearoffs/feature-specification.md#L98-L229)
final class _Routine(
  final ExecutableElement element,
  List<DartType> types, {
  final bool isBody = false,
  final TypeAliasElement? alias,
  final int nth = 0,
}) extends _Scope {
  this : super(_parametersOf(element), types, element.library);

  static List<TypeParameterElement> _parametersOf(Element e) => [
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

  /// The type parameters that nothing stands for yet.
  List<TypeParameterElement> get ownParameters =>
      alias?.typeParameters ?? parameters.sublist(types.length);

  /// This where [arguments] stand for the [ownParameters].
  _Routine instantiate(List<DartType> arguments) => arguments.isEmpty
      ? this
      : _Routine(element, switch (alias) {
          TypeAliasElement(:final typeParameters, :final aliasedType) => [
            for (final t in (aliasedType as InterfaceType).typeArguments)
              normalize(
                substitute(t, typeParameters, arguments),
                library.typeSystem,
              ),
          ],
          null => [...types, ...arguments],
        }, nth: nth);

  bool get hasReceiver =>
      isBody || element is! ConstructorElement && _hasReceiver(element);

  /// How many arguments precede those of the parameters.
  int get offset => hasReceiver || element is LocalFunctionElement ? 1 : 0;

  DartType get returnType => resolve(element.returnType);

  DartType typeOf(FormalParameterElement parameter) => resolve(parameter.type);

  /// The libraries whose source the code of this function reads. An object
  /// gets its fields from every class that it extends.
  Set<LibraryElement> get sources => {
    library,
    if (element is ConstructorElement)
      for (final t
          in (element.enclosingElement as InterfaceElement).allSupertypes)
        t.element.library,
  };

  _Routine get body => _Routine(element, types, isBody: true);
  _Routine get whole => isBody ? _Routine(element, types) : this;

  Declaration get declaration {
    final id = declarationOf(element);
    final arguments = types.isEmpty ? '' : '[${types.map(_typeKey).join(',')}]';
    final time = nth == 0 ? '' : '.$nth';
    return arguments.isEmpty && time.isEmpty && !isBody
        ? id
        : (
            library: id.library,
            name: '${id.name}$arguments$time${isBody ? '.body' : ''}',
          );
  }

  @override
  bool operator ==(Object other) =>
      other is _Routine &&
      other.element == element &&
      other.isBody == isBody &&
      other.alias == alias &&
      other.nth == nth &&
      other.types.length == types.length &&
      other.types.indexed.every((t) => t.$2 == types[t.$1]);

  @override
  int get hashCode => Object.hash(element, isBody, Object.hashAll(types));
}

/// A name that no other type has, whichever library declares its parts. The
/// type parameters of a function type count from the outermost, as [bound]
/// lists them, because their own names do not tell types apart.
/// [Function types](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L2695-L2706)
String _typeKey(DartType type, [List<TypeParameterElement> bound = const []]) {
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
      '${bound.indexOf(element)}$suffix',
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
    switch (type) {
      TypeParameterType(:final element) => !bound.contains(element),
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
          return _isOpen(returnType, all) ||
              formalParameters.any((p) => _isOpen(p.type, all));
        }(),
      _ => false,
    };

/// How many parts [type] has.
int _typeSize(DartType type) =>
    1 + _typeParts(type).fold(0, (n, t) => n + _typeSize(t));

List<DartType> _typeParts(DartType type) => switch (type) {
  InterfaceType(:final typeArguments) => typeArguments,
  RecordType(:final positionalFields, :final namedFields) => [
    for (final f in [...positionalFields, ...namedFields]) f.type,
  ],
  FunctionType(:final formalParameters, :final returnType) => [
    returnType,
    for (final p in formalParameters) p.type,
  ],
  _ => const [],
};

/// Whether [small] is what is left of [large] without some of its parts. Of
/// infinitely many types over finitely many classes, one always is what is
/// left of a later one, by Kruskal's theorem.
bool _embeds(DartType small, DartType large) {
  final parts = _typeParts(large);
  if (parts.any((p) => _embeds(small, p))) return true;
  final head = switch ((small, large)) {
    (InterfaceType(element: final a), InterfaceType(element: final b)) =>
      a == b,
    (RecordType(), RecordType()) || (FunctionType(), FunctionType()) => true,
    _ => small == large,
  };
  if (!head) return false;
  var at = 0;
  for (final part in _typeParts(small)) {
    while (at < parts.length && !_embeds(part, parts[at])) {
      at++;
    }
    if (at++ >= parts.length) return false;
  }
  return true;
}
