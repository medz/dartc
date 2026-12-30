import 'package:dartc_analysis/dartc_analysis.dart';

import 'elements.dart';
import 'types.dart';

/// The type of a function object made from the instance [method]. A covariant
/// parameter takes any object.
/// [Closurization](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L15270-L15278)
FunctionType closurizedType(MethodElement method) =>
    _closurized(method, const []);

/// As [closurizedType] for a [member] that a class with all [interfaces]
/// inherits, or null if neither they nor those above them make a parameter
/// covariant that is not where the member is declared.
/// [Covariant parameters](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L2600-L2625)
FunctionType? inheritedType(
  ExecutableElement member,
  List<InterfaceElement> interfaces,
) {
  final any = member.model.headers.objectOrNull;
  final more = [
    for (final p in member.formalParameters)
      if (!p.isCovariant && p.type.id != any)
        for (final e in interfaces)
          if (isDeclaredCovariant(p, e) || !p.isChecked && isNarrowed(p, e)) p,
  ];
  return more.isEmpty ? null : _closurized(member, more);
}

/// The type of [member] where its covariant parameters and [more] of them take
/// any object.
FunctionType _closurized(
  ExecutableElement member,
  List<FormalParameterElement> more,
) {
  final model = member.model, types = model.types, own = member.type;
  final checked = [
    for (final p in member.formalParameters)
      if (p.isChecked || more.contains(p)) p,
  ];
  if (checked.isEmpty) return own;
  final shape = types.shapeOf(own.id), any = model.headers.objectOrNull;
  final parameters = member.formalParameters;
  final positional = [
    for (final p in parameters)
      if (!p.isNamed) p,
  ];
  return model.type(
    types.function(
      shape.result,
      bounds: [for (var i = 0; i < shape.variableCount; i++) shape.bound(i)],
      positional: [
        for (final (i, p) in positional.indexed)
          checked.contains(p) ? any : shape.positional(i),
      ],
      required: shape.required,
      named: [
        for (var i = 0; i < shape.namedCount; i++)
          if (shape.named(i) case final own)
            checked.any((p) => p.isNamed && p.name == model.text(own.name))
                ? own.withType(any)
                : own,
      ],
    ),
  ) as FunctionType;
}

/// The type of a function object made from [constructor], which has the type
/// parameters of the class, or of the [alias] that named it.
/// [Tear-offs](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.15/constructor-tearoffs/feature-specification.md#L66)
FunctionType constructorType(
  ConstructorElement constructor, [
  TypeAliasElement? alias,
]) {
  final model = constructor.model, owner = constructor.enclosingElement;
  final own = alias == null
      ? constructor.type
      : substitute(
          constructor.type,
          owner.typeParameters,
          (alias.aliasedType as InterfaceType).typeArguments,
        );
  final (first, count) = model.headers.variablesOf(alias?.id ?? owner.id);
  return model.type(model.types.generalize(own.id, first, count))
      as FunctionType;
}

/// Whether [alias] only gives its class another name.
/// [Proper renames](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.15/constructor-tearoffs/feature-specification.md#L202-L210)
bool isProperRename(TypeAliasElement alias) {
  final type = alias.aliasedType, own = alias.typeParameters;
  if (type is! InterfaceType) return false;
  final others = type.element.typeParameters;
  if (own.length != others.length) return false;
  final model = alias.model, names = [for (final p in own) p.type];
  return own.indexed.every((p) {
    final (i, variable) = p;
    if (type.typeArguments[i] != variable.type) return false;
    final bound = substitute(others[i].bound, others, names);
    return model.isSubtypeOf(bound, variable.bound) &&
        model.isSubtypeOf(variable.bound, bound);
  });
}

/// What the type parameters of the extension or extension type around [member]
/// stand for where it is applied to a value of [receiver].
List<DartType> extensionTypes(ExecutableElement member, DartType receiver) {
  final owner = member.enclosingElement as InstanceElement;
  if (owner.typeParameters.isEmpty) return const [];
  if (owner is! ExtensionElement) {
    return (receiver as InterfaceType)
        .asInstanceOf(owner as ExtensionTypeElement)!
        .typeArguments;
  }
  final model = owner.model;
  final types =
      model.program.lookup.argumentsFor(owner.id, receiver.id) ??
      model.program.lookup.argumentsFor(
        owner.id,
        model.promoteToNonNull(receiver).id,
      )!;
  return [for (final type in types) model.type(type)];
}

/// What the type parameters of [owner] stand for where nothing says so.
/// [Instantiation to bound](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L7884-L7890)
List<DartType> boundsOf(Element owner) {
  final model = owner.model;
  final types = switch (owner) {
    ConstructorElement(:final enclosingElement) => model.headers.defaultsOf(
      enclosingElement.id,
    ),
    TypeAliasElement(:final id) ||
    InstanceElement(:final id) ||
    DeclaredFunction(:final id) => model.headers.defaultsOf(id),
    LocalFunctionElement(:final typeParameters, :final source) =>
      defaultArguments(
        model.types,
        typeParameters.first.variable,
        [
          for (final p in typeParameters)
            source.isBounded(p) ? p.bound.id : TypeId.dynamicType,
        ],
        [for (final _ in typeParameters) Variance.covariant],
      ),
    _ => throw StateError('$owner has no type parameters.'),
  };
  return [for (final type in types) model.type(type)];
}

/// Whether [parameter] is covariant in [owner], which declares or inherits its
/// member, because a source says so there or above.
/// [Covariant parameters](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L2575-L2625)
bool isDeclaredCovariant(FormalParameterElement parameter, Element? owner) {
  final method = parameter.owner;
  if (method is! DeclaredFunction || method is ConstructorElement) return false;
  if (owner is! InterfaceElement || method.isStatic) return false;
  final model = method.model,
      slot = method is SetterElement ? Slot.set : Slot.get;
  final written = model.covariance.inside(
    [owner.thisType.id],
    model.declarations.keyOf(
      model.declarations.name(method.id),
      model.declarations.libraryOf(method.id),
      slot,
    ),
  );
  if (written.isEmpty) return false;
  return written.contains(
    parameter.isNamed
        ? Covariance.named(model.program.names.add(parameter.name!))
        : method.formalParameters.indexOf(parameter),
  );
}

/// Whether [parameter] is covariant by class in [owner], which declares or
/// inherits its member.
bool isNarrowed(FormalParameterElement parameter, Element? owner) {
  if (owner is! InterfaceElement || owner is ExtensionTypeElement) return false;
  final method = parameter.owner;
  if (method.isStatic) return false;
  if (method.enclosingElement == owner && _narrows(owner, parameter.type)) {
    return true;
  }
  for (final InterfaceType(:element) in [
    owner.thisType,
    ...owner.allSupertypes,
  ]) {
    final p = _overridden(parameter, element);
    if (p != null && _narrows(element, p.type)) return true;
  }
  return false;
}

/// The parameter for [parameter] of the member that [owner] declares by the
/// same name.
FormalParameterElement? _overridden(
  FormalParameterElement parameter,
  InterfaceElement owner,
) {
  final method = parameter.owner;
  final other = method is SetterElement
      ? owner.getSetter(method.name)
      : owner.getMethod(method.name);
  if (other == null || other.isStatic) return null;
  if (method.name.startsWith('_') && other.library != method.library) {
    return null;
  }
  if (parameter.isNamed) {
    return other.formalParameters
        .where((p) => p.isNamed && p.name == parameter.name)
        .firstOrNull;
  }
  final p = other.formalParameters.elementAtOrNull(
    method.formalParameters.indexOf(parameter),
  );
  return p == null || p.isNamed ? null : p;
}

/// Whether a parameter of [type] can take less where [owner] has narrower type
/// arguments. If the type only names what a function takes, it takes more.
bool _narrows(InterfaceElement owner, DartType type) =>
    !owner.model.isSubtypeOf(
      type,
      substitute(type, owner.typeParameters, [
        for (final _ in owner.typeParameters) owner.model.neverType,
      ]),
    );
