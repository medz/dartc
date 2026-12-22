import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

/// The public interface of [library], with one entry for each declaration and
/// member. A field is described by its accessors and an inherited member as the
/// class that inherits it has it, since a program cannot tell them apart.
Map<String, String> publicInterface(LibraryElement library) => {
  for (final MapEntry(key: name, value: element)
      in library.exportNamespace.definedNames2.entries)
    if (element.isPublic) ..._describe(name, element),
};

Map<String, String> _describe(String name, Element element) =>
    switch (element) {
      InterfaceElement() => {
        name: _header(element),
        for (final constructor in element.constructors)
          if (constructor.isPublic && _isVisible(constructor, element))
            '$name.${constructor.name}':
                '${constructor.isConst ? 'const ' : ''}'
                '${constructor.isFactory ? 'factory ' : ''}'
                '${_function(constructor)}',
        ..._members(name, [
          for (final MapEntry(key: member, value: declaration)
              in element.interfaceMembers.entries)
            if (member.isPublic) declaration,
          for (final declaration in _declared(element))
            if (declaration.isStatic) declaration,
        ]),
      },
      ExtensionElement() => {
        name: 'on ${element.extendedType} ${_variables(element)}',
        ..._members(name, _declared(element).toList()),
      },
      TypeAliasElement() => {
        name: '${_variables(element)} = ${element.aliasedType}',
      },
      ExecutableElement() => {name: _executable(element)},
      _ => {name: '$element'},
    };

Iterable<ExecutableElement> _declared(InstanceElement element) => element
    .methods
    .cast<ExecutableElement>()
    .followedBy(element.getters)
    .followedBy(element.setters);

Map<String, String> _members(String name, List<ExecutableElement> members) => {
  for (final member in members)
    if (member.isPublic) '$name.${member.lookupName}': _executable(member),
};

/// Whether a program can call [constructor]. Nothing outside its library can
/// extend a final class, so that an abstract one cannot be constructed.
bool _isVisible(ConstructorElement constructor, InterfaceElement owner) =>
    constructor.isFactory ||
    !(owner is ClassElement && owner.isAbstract && owner.isFinal);

/// Whether a program can name [element].
bool _isPublic(Element element) =>
    element.isPublic &&
    switch (element.library?.uri.toString()) {
      'dart:_internal' => false,
      // dart:io does not export this one.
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
      if (_isPublic(type.element)) '$type',
  }.toList()..sort();
  final modifiers = [
    if (element is ClassElement) ...[
      if (element.isAbstract && !element.isFinal) 'abstract',
      if (element.isBase) 'base',
      if (element.isInterface) 'interface',
      if (element.isFinal) 'final',
      if (element.isSealed) 'sealed',
      if (element.isMixinClass) 'mixin',
    ],
    element.kind.displayName,
  ];
  return '${modifiers.join(' ')} ${_variables(element)}: '
      '${supertypes.join(', ')}';
}

String _variables(TypeParameterizedElement element) =>
    '<${element.typeParameters.join(', ')}>';

String _executable(ExecutableElement element) {
  final constant = element is GetterElement && element.variable.isConst
      ? ' = ${_constant(element.variable.computeConstantValue())}'
      : '';
  return '${element.isStatic ? 'static ' : ''}${_function(element)}$constant';
}

/// The type with the names and defaults of its parameters.
String _function(ExecutableElement element) {
  final parameters = [
    for (final parameter in element.formalParameters)
      '${parameter.isRequiredNamed ? 'required ' : ''}'
          '${parameter.type} ${parameter.isNamed ? parameter.name : ''}'
          '${parameter.isOptional ? ' = ${_constant(parameter.computeConstantValue())}' : ''}',
  ];
  return '${_result(element.returnType)} ${_variables(element)}'
      '(${parameters.join(', ')})';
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
  final type = value?.type?.element;
  if (type == null) return '$value';
  if (!_isPublic(type)) return 'private';
  return value!.toBoolValue() != null ||
          value.toIntValue() != null ||
          value.toDoubleValue() != null ||
          value.toStringValue() != null ||
          value.isNull
      ? '$value'
      : '${value.type}';
}
