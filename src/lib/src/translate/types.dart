import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
// Only this tells what type parameters are by default.
// ignore: implementation_imports
import 'package:analyzer/src/dart/element/type_system.dart' show TypeSystemImpl;
import 'package:dartc_compiler/hir.dart';

/// The representation of values of [declared], or null if not supported yet.
HirType? valueType(DartType declared) {
  final type = declared.extensionTypeErasure;
  if (type.nullabilitySuffix == .none && type is InterfaceType) {
    if (plainType(type.element) case final plain?) return plain;
  }
  return isTop(type) ||
          type is FunctionType ||
          type is RecordType ||
          type is TypeParameterType ||
          type.isDartCoreNull ||
          type is NeverType ||
          type.isDartAsyncFutureOr ||
          classOf(type) != null
      ? .reference
      : null;
}

String? _role(Element element) {
  if (element.library?.isInSdk != true) return null;
  for (final annotation in element.metadata.annotations) {
    final value = annotation.computeConstantValue();
    if (value?.type?.element
        case ClassElement(
          name: 'pragma',
          library: LibraryElement(isDartCore: true),
        )
        when value!.getField('name')?.toStringValue() == 'dartc:role') {
      return value.getField('options')?.toStringValue();
    }
  }
  return null;
}

final _classes = Expando<Map<String, ClassElement>>();

/// Compiler bindings belong to declarations in the selected runtime library.
extension RuntimeRoles on LibraryElement {
  ClassElement classForRole(String role) =>
      (_classes[this] ??= _classRoles())[role] ??
      (throw StateError('No $role declaration in $uri.'));

  MixinElement mixinForRole(String role) =>
      mixins.singleWhere((mixin) => _role(mixin) == role);

  MethodElement methodForRole(String role) => classes
      .expand((type) => type.methods)
      .singleWhere((method) => method.isStatic && _role(method) == role);

  Map<String, ClassElement> _classRoles() {
    final bindings = <String, ClassElement>{};
    for (final element in classes) {
      final role = _role(element);
      if (role == null) continue;
      if (bindings.containsKey(role)) {
        throw StateError('Duplicate $role in $uri.');
      }
      bindings[role] = element;
    }
    return bindings;
  }
}

/// The public value interface also applies to its implementations in core.
InterfaceType valueInterface(InterfaceElement element) {
  if (element.library.isDartCore && element.isPrivate) {
    for (final type in element.allSupertypes) {
      if (type.isDartCoreInt ||
          type.isDartCoreDouble ||
          type.isDartCoreString) {
        return type;
      }
    }
  }
  return element.thisType;
}

HirType? plainType(InterfaceElement class_) {
  if (!class_.library.isDartCore) return null;
  final type = valueInterface(class_);
  if (type.isDartCoreInt) return .integer;
  if (type.isDartCoreDouble) return .float;
  return type.isDartCoreBool ? .boolean : null;
}

/// Whether objects of [class_] are numbers.
bool _isNumeric(InterfaceElement class_) =>
    class_.library.isDartCore &&
    (class_.name == 'num' ||
        plainType(class_) == .integer ||
        plainType(class_) == .float);

/// Whether every value is of [declared].
bool isTop(DartType declared) {
  final type = declared.extensionTypeErasure;
  if (type is InterfaceType && type.isDartAsyncFutureOr) {
    return isTop(type.typeArguments.single);
  }
  return type is DynamicType ||
      type is VoidType ||
      type.isDartCoreObject && type.nullabilitySuffix == .question;
}

/// Whether the type given is that of numbers, without null.
bool isNumber(DartType? declared) {
  if (declared == null || declared.nullabilitySuffix != .none) return false;
  final type = boundOf(declared);
  return type.nullabilitySuffix == .none &&
      type is InterfaceType &&
      _isNumeric(type.element);
}

/// The type that a value of [type], which can be a type parameter or extension
/// type, has for sure.
DartType boundOf(DartType type) {
  var found = type.extensionTypeErasure;
  while (found is TypeParameterType) {
    found = found.bound.extensionTypeErasure;
  }
  return found;
}

/// Whether what has [type] can be of another type if type arguments of [owner]
/// are subtypes of those known.
///
/// They are used as they are, or as what functions take if [isTaken].
bool mentions(DartType type, Element? owner, {bool isTaken = false}) =>
    switch (type.extensionTypeErasure) {
      TypeParameterType(:final element) =>
        !isTaken && element.enclosingElement == owner,
      InterfaceType(:final typeArguments) => typeArguments.any(
        (argument) => mentions(argument, owner, isTaken: isTaken),
      ),
      FunctionType(
        :final returnType,
        :final formalParameters,
        :final typeParameters,
      ) =>
        boundsMention(typeParameters, owner) ||
            mentions(returnType, owner, isTaken: isTaken) ||
            formalParameters.any(
              (p) => mentions(p.type, owner, isTaken: !isTaken),
            ),
      final RecordType type => fieldsOf(
        type,
      ).any((field) => mentions(field, owner, isTaken: isTaken)),
      _ => false,
    };

/// Whether functions with [parameters] have other bounds if type arguments of
/// [owner] are others than those known.
bool boundsMention(List<TypeParameterElement> parameters, Element? owner) =>
    parameters.any(
      (parameter) => switch (parameter.bound) {
        final bound? =>
          mentions(bound, owner) || mentions(bound, owner, isTaken: true),
        null => false,
      },
    );

/// The types of the fields of [type].
Iterable<DartType> fieldsOf(RecordType type) => [
  for (final field in type.positionalFields) field.type,
  for (final field
      in type.namedFields.toList()..sort((a, b) => a.name.compareTo(b.name)))
    field.type,
];

/// Whether [type] is made of other type parameters than [bound].
bool _hasFree(DartType type, Set<TypeParameterElement> bound) => switch (type) {
  TypeParameterType(:final element) => !bound.contains(element),
  InterfaceType(:final typeArguments) => typeArguments.any(
    (argument) => _hasFree(argument, bound),
  ),
  FunctionType(:final typeParameters) => () {
    final inner = {...bound, ...typeParameters};
    bool isFree(DartType type) => _hasFree(type, inner);
    return isFree(type.returnType) ||
        type.formalParameters.any((p) => isFree(p.type)) ||
        typeParameters.any((p) => p.bound != null && isFree(p.bound!));
  }(),
  RecordType() => fieldsOf(type).any((field) => _hasFree(field, bound)),
  _ => false,
};

/// Whether [type] is made of type parameters.
bool isOpen(DartType type) => switch (type.extensionTypeErasure) {
  TypeParameterType() => true,
  InterfaceType(:final typeArguments) => typeArguments.any(isOpen),
  FunctionType(typeParameters: [_, ...]) && final type => _hasFree(
    type,
    const {},
  ),
  FunctionType(:final returnType, :final formalParameters) =>
    isOpen(returnType) || formalParameters.any((p) => isOpen(p.type)),
  final RecordType type => fieldsOf(type).any(isOpen),
  _ => false,
};

/// The class whose objects, or null, are the values of a type.
InterfaceElement? classOf(DartType? declared) {
  final type = declared == null ? null : boundOf(declared);
  if (type is! InterfaceType || type.isDartAsyncFutureOr) return null;
  final element = type.element;
  return element is ExtensionTypeElement ? null : element;
}

/// The type [declared] as the official runtime calls it.
///
/// Type parameters have the names that [names] gives.
String describeType(
  DartType declared, [
  Map<TypeParameterElement, String> names = const {},
]) {
  final type = declared.extensionTypeErasure;
  if (type is TypeParameterType) {
    final name = names[type.element];
    if (name != null) {
      return type.nullabilitySuffix == .question ? '$name?' : name;
    }
  }
  final suffix = type.nullabilitySuffix == .question ? '?' : '';
  if (type is InterfaceType && type.typeArguments.isNotEmpty) {
    final arguments = type.typeArguments
        .map((argument) => describeType(argument, names))
        .join(', ');
    return '${type.element.displayName}<$arguments>$suffix';
  }
  if (type is RecordType) return '${_describeRecord(type, names)}$suffix';
  if (type is! FunctionType) return type.getDisplayString();
  final text = _describeFunction(type, names);
  return suffix.isEmpty ? text : '($text)$suffix';
}

String _describeRecord(
  RecordType type,
  Map<TypeParameterElement, String> names,
) {
  final named = [
    for (final field
        in type.namedFields.toList()..sort((a, b) => a.name.compareTo(b.name)))
      '${describeType(field.type, names)} ${field.name}',
  ];
  final fields = [
    for (final field in type.positionalFields) describeType(field.type, names),
    if (named.isNotEmpty) '{${named.join(', ')}}',
  ];
  return '(${fields.join(', ')})';
}

/// The text before each parameter type in declaration order, then the result.
List<String> functionTypePrefixes(List<FormalParameterElement> parameters) {
  final parts = <String>[];
  var before = '(', close = '';
  for (final p in parameters) {
    if (parts.isNotEmpty) before += ', ';
    if (close.isEmpty && !p.isRequiredPositional) {
      before += p.isNamed ? '{' : '[';
      close = p.isNamed ? '}' : ']';
    }
    parts.add(p.isRequiredNamed ? '${before}required ' : before);
    before = p.isNamed ? ' ${p.name}' : '';
  }
  return parts..add('$before$close) => ');
}

String _describeFunction(
  FunctionType type,
  Map<TypeParameterElement, String> outer,
) {
  final names = {...outer};
  for (final parameter in type.typeParameters) {
    names[parameter] = 'Y${names.length}';
  }
  String describe(DartType type) => describeType(type, names);
  final parameters = type.formalParameters;
  final text = functionTypePrefixes(parameters);
  final parts = [
    for (final (i, p) in parameters.indexed) '${text[i]}${describe(p.type)}',
    '${text.last}${describe(type.returnType)}',
  ];
  final own = [
    for (final parameter in type.typeParameters)
      if (parameter.bound case final bound? when !isTop(bound))
        '${names[parameter]} extends ${describe(bound)}'
      else
        names[parameter]!,
  ];
  final generic = own.isEmpty ? '' : '<${own.join(', ')}>';
  return '$generic${parts.join()}';
}

/// Whether expressions of [type] never give a value.
bool isNever(DartType? type) =>
    type is NeverType && type.nullabilitySuffix == .none;

/// Whether [type], after erasing extensions and following bounds, has no value.
bool isBottom(DartType? type) {
  var found = type?.extensionTypeErasure;
  while (found is TypeParameterType && found.nullabilitySuffix == .none) {
    found = found.bound.extensionTypeErasure;
  }
  return isNever(found);
}

/// Whether objects of [type] stay as long as variables that have them.
bool isFinalizable(DartType? type) {
  // So is `FutureOr` of one, as the official compiler takes it.
  if (type is InterfaceType && type.isDartAsyncFutureOr) {
    return isFinalizable(type.typeArguments.single);
  }
  final bound = type == null ? null : boundOf(type);
  if (bound is! InterfaceType || bound.element.library.isDartCore) return false;
  final element = bound.element;
  return _finalizable[element] ??= [element.thisType, ...element.allSupertypes]
      .any(
        (type) =>
            type.element.name == 'Finalizable' &&
            '${type.element.library.uri}' == 'dart:ffi',
      );
}

final _finalizable = Expando<bool>();

/// What [parameters] of generic functions are where a call does not tell.
List<DartType> defaultTypesOf(
  List<TypeParameterElement> parameters,
  LibraryElement library,
) => (library.typeSystem as TypeSystemImpl).instantiateTypeFormalsToBounds(
  parameters.cast(),
);

/// Whether objects of [sub] are objects of [superclass] too.
bool isSubclass(InterfaceElement sub, InterfaceElement superclass) =>
    superclassesOf(sub).contains(superclass);

/// Declared supertypes plus the implicit interfaces of enums and closures.
Set<InterfaceElement> superclassesOf(InterfaceElement sub) =>
    _superclasses[sub] ??= {
      sub,
      for (final type in sub.allSupertypes) type.element,
      if (sub is EnumElement)
        sub.library.typeProvider.objectElement.library.classForRole(
          'enumeration',
        ),
      if (sub.library.isDartCore && sub == sub.library.classForRole('closure'))
        sub.library.getClass('Function')!,
    };

final _superclasses = Expando<Set<InterfaceElement>>();
