/// Types of a program with others in place of type parameters, and where its
/// declarations are.
library;

// The analyzer only substitutes the types of members publicly.
// ignore_for_file: implementation_imports
import 'package:analyzer/dart/analysis/utilities.dart' show parseString;
import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/dart/element/type_system.dart';
import 'package:analyzer/src/dart/constant/value.dart'
    show DartObjectImpl, FunctionState, SymbolState;
import 'package:analyzer/src/dart/element/element.dart'
    show
        FormalParameterElementImpl,
        LibraryFragmentImpl,
        TypeAliasElementImpl,
        TypeParameterElementImpl;
import 'package:analyzer/src/dart/element/extensions.dart'
    show FormalParameterElementMixinExtension;
import 'package:analyzer/src/dart/element/type.dart'
    show
        FunctionTypeImpl,
        RecordTypeImpl,
        RecordTypeNamedFieldImpl,
        RecordTypePositionalFieldImpl,
        TypeImpl,
        TypeParameterTypeImpl;
import 'package:analyzer/src/dart/element/type_algebra.dart' show Substitution;
import 'package:analyzer/src/dart/element/type_system.dart' show TypeSystemImpl;
import 'package:analyzer/src/dart/resolver/applicable_extensions.dart'
    show ExtensionsExtensions;
import 'package:analyzer/src/generated/utilities_dart.dart' show ParameterKind;
import 'package:analyzer/src/summary2/informative_data.dart'
    show InformativeDataApplier;

/// Gives a type with each of [parameters] replaced by the one of [arguments] at
/// the same place.
DartType Function(DartType) substitution(
  List<TypeParameterElement> parameters,
  List<DartType> arguments,
) => Substitution.fromPairs2(parameters, arguments).substituteType;

/// [type] with each of [parameters] replaced by the one of [arguments] at the
/// same place.
DartType substitute(
  DartType type,
  List<TypeParameterElement> parameters,
  List<DartType> arguments,
) => substitution(parameters, arguments)(type);

/// A type parameter that no source declares.
TypeParameterElement freshVariable(String name) =>
    TypeParameterElementImpl.synthetic(name: name);

/// Lets [variable], which is fresh, extend [bound].
void setBound(TypeParameterElement variable, DartType bound) =>
    (variable as TypeParameterElementImpl).bound = bound as TypeImpl;

/// A type that is a subtype of nothing but `Object?` and itself, which no
/// program can name.
final DartType someType = TypeParameterTypeImpl(
  element: TypeParameterElementImpl.synthetic(name: '_'),
  nullabilitySuffix: .none,
);

/// The type parameters that [type] names and no function type in it binds, in
/// the order of their first use.
Set<TypeParameterElement> variablesOf(DartType type) => switch (type) {
  TypeParameterType(:final element) => {element},
  InterfaceType(:final typeArguments) => _variablesOf(typeArguments),
  RecordType(:final positionalFields, :final namedFields) => _variablesOf([
    for (final f in positionalFields) f.type,
    for (final f in namedFields) f.type,
  ]),
  FunctionType(
    :final typeParameters,
    :final formalParameters,
    :final returnType,
  ) =>
    _variablesOf([
      for (final p in typeParameters) ?p.bound,
      returnType,
      for (final p in formalParameters) p.type,
    ])..removeAll(typeParameters),
  _ => {},
};

Set<TypeParameterElement> _variablesOf(List<DartType> types) => {
  for (final t in types) ...variablesOf(t),
};

/// The least type without [variables] that every instance of [type] has.
DartType closureOf(
  DartType type,
  Iterable<TypeParameterElement> variables,
  TypeSystem system,
) => (system as TypeSystemImpl).greatestClosure(
  type as TypeImpl,
  variables.toList().cast(),
);

/// The greatest type without [variables] that has every instance of [type].
DartType leastOf(
  DartType type,
  Iterable<TypeParameterElement> variables,
  TypeSystem system,
) => (system as TypeSystemImpl).leastClosure(
  type as TypeImpl,
  variables.toList().cast(),
);

/// What a test narrowed a variable of the type parameter [type] to.
DartType? narrowed(DartType type) =>
    type is TypeParameterTypeImpl ? type.promotedBound : null;

/// The type that stands at run time for all types that mean the same as
/// [type]. An extension type is its representation.
/// [Normalization](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/normalization.md)
DartType normalize(DartType type, TypeSystem system) =>
    (system as TypeSystemImpl).normalize(type.extensionTypeErasure as TypeImpl);

/// What [parameters] stand for where nothing says so.
/// [Instantiation to bound](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L7882-L7888)
List<DartType> boundsOf(
  List<TypeParameterElement> parameters,
  TypeSystem system,
) => (system as TypeSystemImpl).instantiateTypeFormalsToBounds(
  parameters.cast(),
);

/// The record type with fields of the types [positional] and [named].
RecordType recordType(List<DartType> positional, Map<String, DartType> named) =>
    RecordTypeImpl(
      positionalFields: [
        for (final t in positional)
          RecordTypePositionalFieldImpl(type: t as TypeImpl),
      ],
      namedFields: [
        for (final MapEntry(:key, :value) in named.entries)
          RecordTypeNamedFieldImpl(name: key, type: value as TypeImpl),
      ],
      nullabilitySuffix: .none,
    );

/// The type of a function that takes values of the types [parameters] and
/// gives a [result].
FunctionType functionType(DartType result, List<DartType> parameters) =>
    FunctionTypeImpl(
      typeParameters: const [],
      formalParameters: [
        for (final p in parameters)
          FormalParameterElementImpl.synthetic(
            null,
            p as TypeImpl,
            ParameterKind.REQUIRED,
          ),
      ],
      returnType: result as TypeImpl,
      nullabilitySuffix: .none,
    );

/// The type of a function object made from the instance [method]. A covariant
/// parameter takes any [object].
/// [Closurization](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L15268-L15276)
FunctionType closurizedType(MethodElement method, DartType object) {
  final type = method.type as FunctionTypeImpl;
  final covariant = [
    for (final (i, _) in type.formalParameters.indexed) isCovariant(method, i),
  ];
  if (!covariant.contains(true)) return type;
  return FunctionTypeImpl(
    typeParameters: type.typeParameters,
    formalParameters: [
      for (final (i, p) in type.formalParameters.indexed)
        covariant[i] ? p.copyWith(type: object as TypeImpl) : p,
    ],
    returnType: type.returnType,
    nullabilitySuffix: type.nullabilitySuffix,
  );
}

/// The type of a function object made from [constructor], which has the type
/// parameters of the class, or of the [alias] that named it.
/// [Tear-offs](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.15/constructor-tearoffs/feature-specification.md#L66)
FunctionType constructorType(
  ConstructorElement constructor, [
  TypeAliasElement? alias,
]) {
  final own = constructor.enclosingElement.typeParameters;
  final made = alias?.aliasedType as InterfaceType?;
  final type =
      (made == null
              ? constructor.type
              : substitute(constructor.type, own, made.typeArguments))
          as FunctionTypeImpl;
  return FunctionTypeImpl(
    typeParameters: (alias?.typeParameters ?? own).cast(),
    formalParameters: type.formalParameters,
    returnType: type.returnType,
    nullabilitySuffix: type.nullabilitySuffix,
  );
}

/// Whether [alias] only gives its class another name.
/// [Proper renames](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.15/constructor-tearoffs/feature-specification.md#L202-L210)
bool isProperRename(TypeAliasElement alias) =>
    (alias as TypeAliasElementImpl).isProperRename;

/// What the type parameters of a constant function object stand for.
List<DartType> instantiation(DartObject function) =>
    ((function as DartObjectImpl).state as FunctionState).typeArguments ??
    const [];

/// The alias that gives a constant function object its type parameters.
TypeAliasElement? aliasOf(DartObject function) =>
    ((function as DartObjectImpl).state as FunctionState).viaTypeAlias;

/// The library whose private name the constant [symbol] is, if it is one.
LibraryElement? privacyOf(DartObject symbol) =>
    ((symbol as DartObjectImpl).state as SymbolState).library;

/// Whether the parameter at [index] is covariant by declaration or by class,
/// here or in a class that [method] overrides one of.
/// [Covariant parameters](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L2573-L2623)
bool isCovariant(ExecutableElement method, int index) {
  final parameter = method.formalParameters[index];
  final owner = method.enclosingElement;
  if (parameter.isCovariant) return true;
  if (method.isStatic || owner is! InterfaceElement) return false;
  if (owner is ExtensionTypeElement) return false;
  // A narrower argument leaves a parameter with less, unless its type only
  // names what a function takes.
  bool byClass(InterfaceElement owner, DartType type) =>
      !owner.library.typeSystem.isSubtypeOf(
        type,
        substitute(type, owner.typeParameters, [
          for (final _ in owner.typeParameters)
            owner.library.typeProvider.neverType,
        ]),
      );
  if (byClass(owner, parameter.type)) return true;
  for (final t in owner.allSupertypes) {
    final overridden = method is SetterElement
        ? t.element.getSetter(method.name!)
        : t.element.getMethod(method.name!);
    if (overridden == null) continue;
    final p = parameter.isNamed
        ? overridden.formalParameters
              .where((p) => p.name == parameter.name)
              .firstOrNull
        : overridden.formalParameters.elementAtOrNull(index);
    if (p != null && p.isNamed == parameter.isNamed) {
      if (byClass(t.element, p.type)) return true;
    }
  }
  return false;
}

/// What the type parameters of the extension or extension type around [member]
/// stand for where code of [library] applies it to a value of [receiver].
List<DartType> extensionTypes(
  ExecutableElement member,
  DartType receiver,
  LibraryElement library,
) {
  final owner = member.baseElement.enclosingElement as InstanceElement;
  if (owner.typeParameters.isEmpty) return const [];
  if (owner is ExtensionElement) {
    final applied = [owner]
        .applicableTo(targetLibrary: library, targetType: receiver)
        .single;
    return [for (final p in owner.typeParameters) applied.substitution.map[p]!];
  }
  return (receiver as InterfaceType)
      .asInstanceOf(owner as ExtensionTypeElement)!
      .typeArguments;
}

/// How `Type.toString` shows [type]. It is what `_describe` makes at run time:
/// only the shape of a type decides it, so a function names its type parameters
/// by number, after the [outer] ones of the functions around it.
String typeText(DartType type, [List<TypeParameterElement> outer = const []]) {
  String text(DartType type) => typeText(type, outer);
  final own = switch (type) {
    TypeParameterType(:final element) => 'T${outer.lastIndexOf(element)}',
    FunctionType() => _functionText(type, outer),
    InterfaceType(:final element, typeArguments: []) => element.name!,
    InterfaceType(:final element, :final typeArguments) =>
      '${element.name}<${typeArguments.map(text).join(', ')}>',
    RecordType(positionalFields: [final f], namedFields: []) =>
      '(${text(f.type)},)',
    RecordType(:final positionalFields, :final namedFields) => _listed(
      [for (final f in positionalFields) text(f.type)],
      '{',
      [for (final f in namedFields) '${text(f.type)} ${f.name}'],
      '}',
    ),
    _ => type.getDisplayString(),
  };
  return switch (type) {
    FunctionType(nullabilitySuffix: .question) => '($own)?',
    InterfaceType(nullabilitySuffix: .question) ||
    TypeParameterType(nullabilitySuffix: .question) ||
    RecordType(nullabilitySuffix: .question) => '$own?',
    _ => own,
  };
}

String _functionText(FunctionType type, List<TypeParameterElement> outer) {
  final all = [...outer, ...type.typeParameters];
  String text(DartType type) => typeText(type, all);
  final generic = [
    for (final (i, p) in type.typeParameters.indexed)
      switch (p.bound) {
        null ||
        InterfaceType(
          isDartCoreObject: true,
          nullabilitySuffix: .question,
        ) => 'T${outer.length + i}',
        final bound => 'T${outer.length + i} extends ${text(bound)}',
      },
  ];
  final named = [
    for (final p in type.formalParameters)
      if (p.isNamed)
        '${p.isRequired ? 'required ' : ''}${text(p.type)} ${p.name}',
  ];
  final parameters = _listed(
    [
      for (final p in type.formalParameters)
        if (p.isRequiredPositional) text(p.type),
    ],
    named.isEmpty ? '[' : '{',
    named.isEmpty
        ? [
            for (final p in type.formalParameters)
              if (p.isOptionalPositional) text(p.type),
          ]
        : named,
    named.isEmpty ? ']' : '}',
  );
  return '${generic.isEmpty ? '' : '<${generic.join(', ')}>'}$parameters'
      ' => ${text(type.returnType)}';
}

String _listed(
  List<String> first,
  String open,
  List<String> rest,
  String close,
) =>
    '(${[...first, if (rest.isNotEmpty) '$open${rest.join(', ')}$close'].join(', ')})';

/// What a caller keeps about [type], as [setFacts] left it. Types without a
/// name, arguments or fields keep nothing.
Object? factsOf(DartType type) => (type as TypeImpl).facts;
void setFacts(DartType type, Object facts) => (type as TypeImpl).facts = facts;

/// What a caller keeps about all types of [system], as [make] made it.
Object factsOfSystem(TypeSystem system, Object Function() make) =>
    (system as TypeSystemImpl).facts ??= make();

/// Where the name of [element] is.
({String path, int line, int column}) placeOf(ExecutableElement element) {
  final fragment = element.firstFragment;
  final unit = fragment.libraryFragment as LibraryFragmentImpl;
  final path = unit.source.fullName;
  // One from the cache has no offsets until somebody asks.
  if (unit.codeOffset == null) {
    InformativeDataApplier().applyFromUnit(
      unit,
      parseString(content: unit.source.contents.data).unit,
    );
  }
  final at = unit.lineInfo.getLocation(fragment.nameOffset ?? fragment.offset);
  return (path: path, line: at.lineNumber, column: at.columnNumber);
}
