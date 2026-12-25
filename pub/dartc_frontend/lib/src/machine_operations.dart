part of '../dartc_frontend.dart';

/// The operations of the machine that a function of `package:tls` can name with
/// `@pragma('dartc:machine', name)`. They have the names of the functions in the
/// core libraries that it calls instead.
const _machineOperations = {
  'cipherRound',
  'hasCipherInstructions',
  'highProduct',
  'lastCipherRound',
  'lowProduct',
  'multiplyHigh',
  'reversedBytes',
};

/// The operation that gives what [function] returns. Its body says the same in
/// Dart for other compilers, and for a dartc that does not know the name.
String? _machineOperation(ExecutableElement function) {
  if (!'${function.library.uri}'.startsWith('package:tls/')) return null;
  final name = _pragma(function, 'dartc:machine')?.toStringValue();
  return _machineOperations.contains(name) ? name : null;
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
