import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

/// Writes the types of the analyzer as `TypeTexts` does those of this package.
final class ReferenceTexts() {
  final _around = <TypeParameterElement, String>{};

  String of(DartType type) {
    if (type.alias == null || type is! InvalidType) {
      final suffix = '$type'.endsWith('?') && type is! DynamicType ? '?' : '';
      switch (type) {
        case TypeParameterType():
          final known = '$type'.endsWith(' & ${type.element.bound}')
              ? -1
              : '$type'.indexOf(' & ');
          return '${_around[type.element] ?? type.element.name}$suffix'
              '${known < 0 ? '' : '$type'.substring(known)}';
        case NeverType() when suffix == '?':
          return 'Null';
        case FunctionType():
          return _function(type) + suffix;
        case RecordType():
          return _record(type) + suffix;
        case InterfaceType(:final element, :final typeArguments):
          final arguments = typeArguments.map(of).join(', ');
          return '${element.name}'
              '${arguments.isEmpty ? '' : '<$arguments>'}$suffix';
      }
    }
    return '$type';
  }

  String _function(FunctionType type) {
    final variables = type.typeParameters;
    for (final variable in variables) {
      _around[variable] = String.fromCharCode(0x41 + _around.length);
    }
    final parameters = type.formalParameters;
    final optional = [
      for (final parameter in parameters)
        if (parameter.isOptionalPositional) of(parameter.type),
    ];
    final named = [
      for (final parameter in parameters)
        if (parameter.isNamed)
          (parameter.name!, of(parameter.type), parameter.isRequiredNamed),
    ];
    final all = [
      for (final parameter in parameters)
        if (parameter.isRequiredPositional) of(parameter.type),
      if (optional.isNotEmpty) '[${optional.join(', ')}]',
      if (named.isNotEmpty) _named(named),
    ];
    final bounds = [
      for (final variable in variables)
        switch (variable.bound) {
          null => _around[variable]!,
          final bound when of(bound) == 'Object?' => _around[variable]!,
          final bound => '${_around[variable]} extends ${of(bound)}',
        },
    ];
    final text =
        '${of(type.returnType)} Function'
        '${variables.isEmpty ? '' : '<${bounds.join(', ')}>'}'
        '(${all.join(', ')})';
    variables.forEach(_around.remove);
    return text;
  }

  static String _named(List<(String, String, bool)> named) {
    named.sort((a, b) => a.$1.compareTo(b.$1));
    return '{${[for (final (name, type, isRequired) in named) '${isRequired ? 'required ' : ''}$type $name'].join(', ')}}';
  }

  String _record(RecordType type) {
    final fields = [
      for (final field in type.positionalFields) of(field.type),
      if (type.namedFields.isNotEmpty)
        _named([
          for (final field in type.namedFields)
            (field.name, of(field.type), false),
        ]),
    ];
    final comma = type.positionalFields.length == 1 && type.namedFields.isEmpty
        ? ','
        : '';
    return '(${fields.join(', ')}$comma)';
  }
}
