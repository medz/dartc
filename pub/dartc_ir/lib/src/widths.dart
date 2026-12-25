part of '../ssa.dart';

enum AccessWidth(final int bytes) {
  byte(1),
  half(2),
  word32(4),
  word(8),
}

/// How many bytes the lanes of a value take.
const laneBytes = 16;

/// What is done to each lane of sixteen bytes. Lanes that are floating have 32 or
/// 64 bits, and each result is rounded to that. A product keeps its low bits and
/// is of lanes of 16 or 32 bits.
///
/// The last ones take all sixteen bytes. A round of AES substitutes the bytes of
/// a block, turns its rows, mixes its columns unless it is the last one, and adds
/// the key. A polynomial product is of the low or the high halves, and carries
/// nothing. [takeBytes] gives those bytes of the first operand whose numbers,
/// below 16, are in the second.
enum LaneArithmetic() {
  add,
  subtract,
  multiply,
  and,
  or,
  xor,
  addFloating,
  subtractFloating,
  multiplyFloating,
  divideFloating,
  equal,
  greater,
  greaterUnsigned,
  equalFloating,
  lessFloating,
  lessOrEqualFloating,
  aesRound,
  aesLastRound,
  polynomialLow,
  polynomialHigh,
  takeBytes,
}

/// Where the bits of each lane go. Those that come in are zeros, or copies of the
/// sign.
enum LaneShift() {
  left,
  right,
  rightSigned,
}

extension PassedValues<O extends Operation> on FunctionBody<O> {
  /// [values] with each parameter that an edge gives one of them.
  Set<ValueId> passedOn(Set<ValueId> values) {
    if (values.isEmpty) return values;
    final all = {...values}, edges = blocks.expand((b) => b.end.edges);
    final parameters = {for (final b in blocks) b.id: b.parameters};
    for (var known = 0; known != all.length;) {
      known = all.length;
      for (final edge in edges) {
        for (final (i, argument) in edge.arguments.indexed) {
          if (all.contains(argument)) all.add(parameters[edge.block]![i]);
        }
      }
    }
    return all;
  }
}
