part of '../ssa.dart';

/// Where a call stands in the source, for a stack trace. A call in a body that
/// has taken the place of a call of [function] also has the line [within] which
/// that call stood. Both are null where the call stands where it was written.
final class const SourceLine(
  /// Counting from 1, or 0 where it is not known.
  final int line, {
  final Declaration? function,
  final SourceLine? within,
}) {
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
      other.within == within;

  @override
  int get hashCode => Object.hash(line, function, within);
}
