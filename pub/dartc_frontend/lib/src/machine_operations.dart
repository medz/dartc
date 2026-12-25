part of '../dartc_frontend.dart';

/// The operations of the machine that a function of any package can name with
/// `@pragma('dartc:machine', name)`. They have the names of the functions of the
/// core libraries that they are, and take two ints and give one.
const _machineOperations = {'multiplyHigh', 'carryOf'};

/// The operation that gives what [function] returns. Its body says the same in
/// Dart for a compiler that does not know the name, so one that is unknown or
/// has other parameters here means nothing.
String? _machineOperation(ExecutableElement function) {
  if (!function.isStatic) return null;
  final name = _pragma(function, 'dartc:machine')?.toStringValue();
  final FunctionType(:returnType, :formalParameters, :typeParameters) =
      function.type;
  return _machineOperations.contains(name) &&
          typeParameters.isEmpty &&
          formalParameters.length == 2 &&
          formalParameters.every((p) => p.isRequiredPositional) &&
          [
            returnType,
            for (final p in formalParameters) p.type,
          ].every((t) => t.isDartCoreInt && t.nullabilitySuffix == .none)
      ? name
      : null;
}

/// The options of the pragma [name] at [element], or null if there is none.
DartObject? _pragma(Element element, String name) {
  for (final a in element.metadata.annotations) {
    if (a.element?.enclosingElement?.name != 'pragma') continue;
    final value = a.computeConstantValue();
    if (value?.getField('name')?.toStringValue() != name) continue;
    return value!.getField('options');
  }
  return null;
}
