import 'class.dart';
import 'value.dart';

/// An object known when compiling, which never changes.
///
/// [fields] gives every field an `int`, `double`, `bool`, null or another
/// constant. An array has [elements], which are constants, or are bytes.
/// Constants are told apart by themselves.
final class HirConstObject(
  final HirClass target,
  Map<HirField, Object?> fields, [
  final List<Object?>? elements,
]) {
  final Map<HirField, Object?> fields = .unmodifiable(fields);

  @override
  String toString() {
    final all = [for (final field in target.fields) fields[field], ?elements];
    return '${target.name}(${all.join(', ')})';
  }
}

/// A program variable starting with the constant [initial] value.
/// For a shared variable [place] records its byte offset when the
/// program assigns storage to its value or initialization flag.
final class HirGlobal(
  final String name,
  final HirType type,
  final Object? initial, [
  final void Function(int)? place,
]);

/// Whether a constant's field or a global of [type] can be [value].
bool isConstant(HirType type, Object? value) => switch (type) {
  .integer => value is int,
  .float => value is double,
  .boolean => value is bool,
  .reference => value == null || value is HirConstObject,
};
