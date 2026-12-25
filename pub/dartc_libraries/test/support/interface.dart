import 'dart:io';

import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/nullability_suffix.dart';
import 'package:analyzer/dart/element/type.dart';

/// The file with the lines of the public interface that dart:[name] promises.
File interfaceOf(String name) => File('interface/$name.txt');

/// The public interface of [library], with a line for each declaration and
/// member, in an order that no edit changes. A field is described by its
/// accessors, and a member that a public supertype declares alike is left out,
/// since a program cannot tell where else it comes from.
List<String> linesOf(LibraryElement library) => [
  for (final MapEntry(key: name, value: element)
      in library.exportNamespace.definedNames2.entries)
    if (element.isPublic) ..._describe(name, element),
]..sort();

/// What [declared] lacks of [promised] and adds to it.
List<String> differences(List<String> promised, List<String> declared) => [
  for (final line in promised.toSet().difference(declared.toSet()))
    'lacks $line',
  for (final line in declared.toSet().difference(promised.toSet()))
    'adds $line',
];

Iterable<String> _describe(String name, Element element) => switch (element) {
  InterfaceElement() => [
    '$name: ${_header(element)}',
    for (final constructor in element.constructors)
      if (constructor.isPublic && _isVisible(constructor, element))
        '$name.${constructor.name}: '
            '${constructor.isConst ? 'const ' : ''}'
            '${constructor.isFactory ? 'factory ' : ''}'
            '${_function(constructor)}',
    ..._members(name, [
      for (final member in element.interfaceMembers.values)
        if (member.isPublic && !_isInherited(member, element)) member,
      for (final member in _declared(element))
        if (member.isStatic) member,
    ]),
  ],
  ExtensionElement() => [
    '$name: extension${_variables(element.typeParameters)} '
        'on ${_type(element.extendedType)}',
    ..._members(name, _declared(element)),
  ],
  TypeAliasElement() => [
    '$name: typedef${_variables(element.typeParameters)} '
        '${_type(element.aliasedType)}',
  ],
  ExecutableElement() => ['$name: ${_executable(element)}'],
  // dynamic and Never.
  _ => [name],
};

Iterable<ExecutableElement> _declared(InstanceElement element) => element
    .methods
    .cast<ExecutableElement>()
    .followedBy(element.getters)
    .followedBy(element.setters);

Iterable<String> _members(String name, Iterable<ExecutableElement> members) => [
  for (final member in members)
    if (member.isPublic) '$name.${member.lookupName}: ${_executable(member)}',
];

/// Whether a public supertype of [owner] declares [member] with the same
/// signature.
bool _isInherited(ExecutableElement member, InterfaceElement owner) {
  final name = member.lookupName!;
  final described = _executable(member);
  return owner.allSupertypes.any((type) {
    if (!_isPublic(type.element)) return false;
    final own = switch (member) {
      GetterElement() => type.getGetter(name),
      SetterElement() => type.getSetter(member.displayName),
      _ => type.getMethod(name),
    };
    return own != null && _executable(own) == described;
  });
}

/// Whether a program can call [constructor]. Nothing outside its library can
/// extend a final class, so that an abstract one cannot be constructed.
bool _isVisible(ConstructorElement constructor, InterfaceElement owner) =>
    constructor.isFactory ||
    !(owner is ClassElement && owner.isAbstract && owner.isFinal);

/// Whether a program can name [element].
bool _isPublic(Element element) =>
    element.isPublic &&
    switch (element.library?.uri.toString()) {
      // The parts of a Dart SDK that its libraries share.
      'dart:_internal' => false,
      'dart:_http' => element.name != 'ServerSocketBase',
      // dart:typed_data and dart:isolate export all their public classes.
      'package:dartc_libraries/typed_data/views.dart' ||
      'package:dartc_libraries/isolate/internal.dart' => true,
      final uri? => !uri.startsWith('package:'),
      null => true,
    };

String _header(InterfaceElement element) {
  // A private supertype is not a promise, so the public ones that it brings
  // stand for it.
  final supertypes = {
    for (final type in element.allSupertypes)
      if (_isPublic(type.element) && !type.isDartCoreObject) _type(type),
  }.toList()..sort();
  return [
    if (element is ClassElement) ...[
      if (element.isAbstract && !element.isFinal) 'abstract',
      if (element.isBase) 'base',
      if (element.isInterface) 'interface',
      if (element.isFinal) 'final',
      if (element.isSealed) 'sealed',
      if (element.isMixinClass) 'mixin',
    ],
    '${switch (element) {
      ClassElement() => 'class',
      EnumElement() => 'enum',
      MixinElement() => 'mixin',
      _ => 'extension type',
    }}${_variables(element.typeParameters)}',
    if (supertypes.isNotEmpty) 'is ${supertypes.join(', ')}',
  ].join(' ');
}

String _variables(List<TypeParameterElement> variables) => variables.isEmpty
    ? ''
    : '<${[for (final variable in variables) '${variable.name}'
            '${variable.bound == null ? '' : ' extends ${_type(variable.bound!)}'}'].join(', ')}>';

String _executable(ExecutableElement element) {
  final constant = element is GetterElement && element.variable.isConst
      ? ' = ${_constant(element.variable.computeConstantValue())}'
      : '';
  final kind = switch (element) {
    GetterElement() => 'get ',
    SetterElement() => 'set ',
    _ => '',
  };
  return '${element.isStatic ? 'static ' : ''}$kind${_function(element)}'
      '$constant';
}

String _function(ExecutableElement element) => element is GetterElement
    ? _type(_result(element.returnType))
    : '${_type(_result(element.returnType))} '
          '${_variables(element.typeParameters)}'
          '${_parameters(element.formalParameters, hasDefaults: true)}';

/// The types of [parameters], with the names of those that a call names.
String _parameters(
  List<FormalParameterElement> parameters, {
  bool hasDefaults = false,
}) {
  String text(FormalParameterElement parameter) => [
    if (parameter.isRequiredNamed) 'required',
    _type(parameter.type),
    if (parameter.isNamed) parameter.name!,
    if (hasDefaults && parameter.isOptional && parameter.hasDefaultValue)
      '= ${_constant(parameter.computeConstantValue())}',
  ].join(' ');

  final named = [
    for (final parameter in parameters)
      if (parameter.isNamed) text(parameter),
  ]..sort();
  final optional = [
    for (final parameter in parameters)
      if (parameter.isOptionalPositional) text(parameter),
  ];
  return '(${[for (final parameter in parameters)
    if (parameter.isRequiredPositional) text(parameter), if (optional.isNotEmpty) '[${optional.join(', ')}]', if (named.isNotEmpty) '{${named.join(', ')}}'].join(', ')})';
}

/// The type as the language writes it. An alias stands for what it names.
String _type(DartType type) {
  final text = switch (type) {
    InterfaceType(:final element, :final typeArguments) =>
      typeArguments.isEmpty
          ? element.name!
          : '${element.name}<${typeArguments.map(_type).join(', ')}>',
    TypeParameterType(:final element) => element.name!,
    FunctionType() =>
      '${_type(type.returnType)} Function${_variables(type.typeParameters)}'
          '${_parameters(type.formalParameters)}',
    RecordType(:final positionalFields, :final namedFields) =>
      '(${[
        for (final field in positionalFields) _type(field.type),
        if (positionalFields.length == 1 && namedFields.isEmpty) '',
        if (namedFields.isNotEmpty) '{${[for (final field in namedFields) '${_type(field.type)} ${field.name}'].join(', ')}}',
      ].join(', ')})',
    VoidType() => 'void',
    DynamicType() => 'dynamic',
    NeverType() => 'Never',
    _ => throw StateError('No text for $type.'),
  };
  return type.nullabilitySuffix == NullabilitySuffix.question ? '$text?' : text;
}

/// The first public supertype stands for a private class.
DartType _result(DartType type) => switch (type) {
  InterfaceType(:final element, :final allSupertypes) when element.isPrivate =>
    allSupertypes
            .where((type) => _isPublic(type.element) && !type.isDartCoreObject)
            .firstOrNull ??
        type,
  _ => type,
};

/// The value of a scalar or String. Another object shows only its class, and
/// one of a private class only that it is private.
String _constant(DartObject? value) {
  if (value == null || value.isNull) return 'null';
  if (value.toStringValue() case final text?) return "'$text'";
  final scalar =
      value.toBoolValue() ?? value.toIntValue() ?? value.toDoubleValue();
  if (scalar != null) return '$scalar';
  final type = value.type;
  return type == null || type.element != null && !_isPublic(type.element!)
      ? 'private'
      : _type(type);
}
