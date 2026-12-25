import 'package:dartc_analysis/dartc_analysis.dart';

import 'elements.dart';
import 'types.dart';

/// The type of a function object made from the instance [method]. A covariant
/// parameter takes any object.
/// [Closurization](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L15268-L15276)
FunctionType closurizedType(MethodElement method) {
  final model = method.model, types = model.types, own = method.type;
  if (!method.formalParameters.any((p) => p.isChecked)) return own;
  final shape = types.shapeOf(own.id), any = model.headers.objectOrNull;
  final parameters = method.formalParameters;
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
          p.isChecked ? any : shape.positional(i),
      ],
      required: shape.required,
      named: [
        for (var i = 0; i < shape.namedCount; i++)
          if (shape.named(i) case final own)
            parameters.any(
                  (p) =>
                      p.isNamed &&
                      p.name == model.text(own.name) &&
                      p.isChecked,
                )
                ? own.withType(any)
                : own,
      ],
    ),
  ) as FunctionType;
}

/// The type of a function object made from [constructor], which has the type
/// parameters of the class, or of the [alias] that named it.
/// [Tear-offs](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.15/constructor-tearoffs/feature-specification.md#L66)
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
/// [Proper renames](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.15/constructor-tearoffs/feature-specification.md#L202-L210)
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
/// [Instantiation to bound](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L7882-L7888)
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

/// Whether [parameter] is covariant because a source says so, here or in a
/// class whose member this overrides.
/// [Covariant parameters](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L2573-L2623)
bool findCovariant(FormalParameterElement parameter) {
  final method = parameter.owner;
  if (method is! DeclaredFunction || method is ConstructorElement) return false;
  if (method.enclosingElement is! InstanceElement) return false;
  final model = method.model;
  final written = model.covariance.of(
    method.id,
    method is SetterElement ? .set : .get,
  );
  final name = model.program.names.add(parameter.name ?? '');
  return written.contains(
    parameter.isNamed
        ? Covariance.named(name)
        : method.formalParameters.indexOf(parameter),
  );
}

/// Whether [parameter] is covariant by class.
bool findCovariantByClass(FormalParameterElement parameter) {
  final method = parameter.owner, owner = method.enclosingElement;
  if (method.isStatic || owner is! InterfaceElement) return false;
  if (owner is ExtensionTypeElement) return false;
  if (_narrows(owner, parameter.type)) return true;
  final index = method.formalParameters.indexOf(parameter);
  for (final t in owner.allSupertypes) {
    final overridden = method is SetterElement
        ? t.element.getSetter(method.name)
        : t.element.getMethod(method.name);
    if (overridden == null) continue;
    final p = parameter.isNamed
        ? overridden.formalParameters
              .where((p) => p.name == parameter.name)
              .firstOrNull
        : overridden.formalParameters.elementAtOrNull(index);
    if (p != null &&
        p.isNamed == parameter.isNamed &&
        _narrows(t.element, p.type)) {
      return true;
    }
  }
  return false;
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
