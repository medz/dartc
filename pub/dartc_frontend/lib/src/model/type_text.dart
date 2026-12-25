import 'elements.dart';
import 'types.dart';

/// How `Type.toString` shows [type]. It is what `_describe` makes at run time:
/// only the shape of a type decides it, so a function names its type parameters
/// by number, after the [outer] ones of the functions around it.
String typeText(DartType type, [List<TypeParameterElement> outer = const []]) {
  String text(DartType type) => typeText(type, outer);
  final own = switch (type) {
    TypeParameterType(:final element) => 'T${outer.lastIndexOf(element)}',
    FunctionType() => _functionText(type, outer),
    InterfaceType(:final element, typeArguments: []) => element.name,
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
    _ => type.key,
  };
  if (!type.isNullable) return own;
  return type is FunctionType ? '($own)?' : '$own?';
}

String _functionText(FunctionType type, List<TypeParameterElement> outer) {
  final all = [...outer, ...type.typeParameters];
  String text(DartType type) => typeText(type, all);
  final generic = [
    for (final (i, p) in type.typeParameters.indexed)
      p.bound == type.model.objectQuestionType
          ? 'T${outer.length + i}'
          : 'T${outer.length + i} extends ${text(p.bound)}',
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
