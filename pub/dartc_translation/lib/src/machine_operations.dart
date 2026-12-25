part of '../dartc_translation.dart';

/// The operations of the machine that a function of `package:tls` can name with
/// `@pragma('dartc:machine', name)`. They have the names of the functions of the
/// core libraries that they are.
const _machineOperations = {'multiplyHigh'};

/// The operation that gives what [function] returns. Its body says the same in
/// Dart for other compilers, and for a dartc that does not know the name.
String? _machineOperation(ExecutableElement function) {
  if (!'${function.library.uri}'.startsWith('package:tls/')) return null;
  final name = _pragma(function.annotations, 'dartc:machine')?.text;
  return _machineOperations.contains(name) ? name : null;
}

/// The options of the pragma [name] in the [annotations] of something, or null
/// if there is none.
Constant? _pragma(List<Constant> annotations, String name) {
  for (final a in annotations) {
    final type = a.type;
    if (type is! InterfaceType || type.element.name != 'pragma') continue;
    if (a.field('name')?.text == name) return a.field('options');
  }
  return null;
}
