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
extension type const ValueId(int index) implements Object {
  /// This value in a list of its own. Numbers start over in every function,
  /// so operands, parameters and edges can share the same short lists.
  List<ValueId> get asList => index >>> _bits == 0
      ? _singles[index] ??= .unmodifiableOf([this])
      : .unmodifiableOf([this]);

  // Keep the range of one byte of packed numbers, whatever the largest
  // function needs.
  static const _bits = 7;
  static final _singles = List<List<ValueId>?>.filled(1 << _bits, null);
}

/// [values] in a list that never changes.
List<ValueId> lasting(Iterable<ValueId> values) {
  if (values.isEmpty) return const <ValueId>[];
  if (values is List<ValueId> && values.length == 1) return values.first.asList;
  return .unmodifiableOf(values);
}

/// Identifies a control-flow destination within a function.
extension type const BlockId(int index) implements Object {}

const commandError = Declaration(
  library: 'dartc:runtime',
  name: 'commandError',
);

/// Where a call stands in the source, for a stack trace: a line of [function].
/// A call in a body that has taken the place of a call of that function also
/// has the line [within] which that call stood.
final class const SourceLine(
  /// Counting from 1, or 0 where it is not known.
  final int line, {

  /// What names it in the labels, or null for the function that has the call.
  final Declaration? function,
  final SourceLine? within,

  /// Whether the call may not become a jump, which leaves the frame first.
  final bool keepsFrame = false,
}) {
  SourceLine get keepingFrame =>
      SourceLine(line, function: function, within: within, keepsFrame: true);

  /// This line of [callee], once its body has taken the place of a call of it
  /// at [call].
  SourceLine movedInto(Declaration callee, SourceLine? call) => SourceLine(
    line,
    function: function ?? callee,
    within: within?.movedInto(callee, call) ?? call ?? const SourceLine(0),
  );

  @override
  bool operator ==(Object other) =>
      other is SourceLine &&
      other.line == line &&
      other.function == function &&
      other.within == within &&
      other.keepsFrame == keepsFrame;

  @override
  int get hashCode => Object.hash(line, function, within);
}
