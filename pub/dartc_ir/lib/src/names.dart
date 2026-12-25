part of '../ssa.dart';

/// A top-level function, by its library and name. All that names one function
/// can share this object.
final class const Declaration({
  required final String library,
  required final String name,
}) {
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Declaration && name == other.name && library == other.library;

  @override
  int get hashCode => library.hashCode * 31 + name.hashCode;

  @override
  String toString() => '$library $name';
}

/// Identifies a definition or parameter within a function.
extension type const ValueId(int index) implements Object {}

/// Identifies a control-flow destination within a function.
extension type const BlockId(int index) implements Object {}

const commandError = Declaration(
  library: 'dartc:runtime',
  name: 'commandError',
);
