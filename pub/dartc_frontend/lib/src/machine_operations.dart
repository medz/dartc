part of '../dartc_frontend.dart';

/// The operations of the machine that a function of any package can name with
/// `@pragma('dartc:machine', name)`, each with the function of the core
/// libraries that it is. All take two ints and give one.
const _machineOperations = {
  // The upper 64 bits of the product of two unsigned words.
  'multiplyHigh': 'multiplyHigh',
  // One if the first unsigned word is less than the second, or else zero.
  'carryOf': 'carryOf',
};

/// The operation that gives what [function] returns. Its body says the same in
/// Dart for a compiler that does not know the name, so one that is unknown or
/// has other parameters here means nothing.
String? _machineOperation(ExecutableElement function) {
  final annotations = function.metadata.annotations;
  if (annotations.isEmpty || !function.isStatic && function is MethodElement) {
    return null;
  }
  for (final a in annotations) {
    if (a.element?.enclosingElement?.name != 'pragma') continue;
    final value = a.computeConstantValue();
    if (value?.getField('name')?.toStringValue() != 'dartc:machine') continue;
    final name = value?.getField('options')?.toStringValue();
    final parameters = function.formalParameters;
    final fits =
        function.typeParameters.isEmpty &&
        _isInt(function.returnType) &&
        parameters.length == 2 &&
        parameters.every((p) => p.isRequiredPositional && _isInt(p.type));
    return fits ? _machineOperations[name] : null;
  }
  return null;
}

bool _isInt(DartType type) =>
    type.isDartCoreInt && type.nullabilitySuffix == .none;
