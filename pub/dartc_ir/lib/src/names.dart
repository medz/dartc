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

  /// Whether this is only for a file beside the program. The code is then what
  /// it is without lines, and equal code of several places becomes one.
  final bool isNoted = false,

  /// Other places that the same call stands for, in code that became one.
  final List<SourceLine> others = const [],
}) {
  /// How many [others] are kept. One more than a trace tells, which shows that
  /// there are more.
  static const _mostOthers = 3;

  SourceLine get keepingFrame =>
      SourceLine(line, function: function, within: within, keepsFrame: true);

  /// This line for a call that also stands for one at [other].
  SourceLine or(SourceLine? other) {
    if (other == null || others.length == _mostOthers) return this;
    final own = SourceLine(
      other.line,
      function: other.function,
      within: other.within,
      isNoted: isNoted,
    );
    final more = [
      for (final line in [own, ...other.others])
        if (line != this && !others.contains(line)) line,
    ];
    return more.isEmpty
        ? this
        : SourceLine(
            line,
            function: function,
            within: within,
            isNoted: isNoted,
            others: [...others, ...more.take(_mostOthers - others.length)],
          );
  }

  /// This line of [callee], once its body has taken the place of a call of it
  /// at [call].
  SourceLine movedInto(Declaration callee, SourceLine? call) => SourceLine(
    line,
    function: function ?? callee,
    within: within?.movedInto(callee, call) ?? call ?? const SourceLine(0),
    isNoted: isNoted || (call?.isNoted ?? false),
    others: others.isEmpty
        ? others
        : [for (final other in others) other.movedInto(callee, call)],
  );

  /// Whether [other] is the same place, whatever [others] it has.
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

/// Each String service is a runtime function. Allocating ones can collect.
const copyString = Declaration(library: 'dartc:runtime', name: 'copyString');
const joinStrings = Declaration(library: 'dartc:runtime', name: 'joinStrings');

final stringSignatures = {
  copyString: CallSignature(references: {0, 2}),
  joinStrings: CallSignature(returnsReference: true),
};

/// The functions of `dart:core` that make the text of numbers. Every unit of
/// it is narrow, and what only looks at it can have it in another form.
const integerString = Declaration(library: 'dart:core', name: '_intText');
const floatingString = Declaration(library: 'dart:core', name: '_doubleText');

/// The functions of `dart:core` that give the text of one unit and compare two
/// texts. What compares such a text can compare the unit.
const unitText = Declaration(library: 'dart:core', name: '_textOfUnit');
const textEquals = Declaration(
  library: 'dart:core',
  name: '_textEquals<object,object>',
);
