part of '../lir.dart';

/// Sixteen bytes in as many lanes of one width as they hold. Only operations
/// on lanes read them, and parameters that every edge gives lanes. No call
/// preserves a register for them.
sealed class LaneOp() implements WordOp;

final class LoadLanes(final ValueId address, [final int offset = 0])
    extends WordOp
    implements LaneOp;

final class StoreLanes(
  final ValueId address,
  final ValueId value, [
  final int offset = 0,
]) extends WordOp;

/// The low part of [value] in every lane. A [floating] one is a double.
final class RepeatLane(
  final ValueId value,
  final AccessWidth width, {
  final bool floating = false,
}) extends ComputeOp implements LaneOp;

/// Computes each lane from the same lane of [left] and [right].
final class BinaryLanes(
  final LaneArithmetic operation,
  final AccessWidth width,
  final ValueId left,
  final ValueId right,
) extends ComputeOp implements LaneOp;

/// Each lane of [ifTrue] where that of [condition] has all of its bits, and of
/// [ifFalse] where it has none.
final class SelectLanes(
  final ValueId condition,
  final ValueId ifTrue,
  final ValueId ifFalse,
) extends ComputeOp implements LaneOp;

/// The bytes of [value] from the one numbered [first] on. What follows the last
/// of them is undefined.
final class HighLanes(final ValueId value, final int first)
    extends ComputeOp
    implements LaneOp;

/// The bytes of each number of [width] in [value] in the other order.
final class SwapLanes(final ValueId value, final AccessWidth width)
    extends ComputeOp
    implements LaneOp;

/// The word at [index] of two, lowest first. A [floating] one is a double.
final class LaneWord(
  final ValueId value,
  final int index, {
  final bool floating = false,
}) extends ComputeOp;

/// The highest bit of each lane of [width], 32 bits or a word, the first one
/// lowest.
final class LaneSigns(final ValueId value, final AccessWidth width)
    extends ComputeOp;

/// The doubles [left] and [right], the lower one first.
final class JoinWords(final ValueId left, final ValueId right)
    extends ComputeOp
    implements LaneOp;

/// The square root of each floating lane.
final class RootLanes(final ValueId value, final AccessWidth width)
    extends ComputeOp
    implements LaneOp;

/// The two floating lanes of 32 bits in one half of [value], as doubles.
final class WidenLanes(final ValueId value, {required final bool upper})
    extends ComputeOp
    implements LaneOp;

/// Two doubles rounded to 32 bits, below zero bits.
final class NarrowLanes(final ValueId value)
    extends ComputeOp
    implements LaneOp;

/// Shifts each lane of 16 or 32 bits by the word [count], which is below the
/// number of its bits, and a constant if those are 16.
final class ShiftLanes(
  final LaneShift shift,
  final ValueId value,
  final ValueId count, {
  final AccessWidth width = .word32,
}) extends ComputeOp implements LaneOp;

/// Two lanes of 32 bits from [left] and then two from [right], which pairs of
/// bits in [order] number from the lowest on.
final class ShuffleLanes(
  final ValueId left,
  final ValueId right,
  final int order,
) extends ComputeOp implements LaneOp;

/// Two words, each the sum of the lanes in the same half of [value], numbers of
/// [width] without a sign. A word is no such width, as it is its own sum.
final class SumHalves(final ValueId value, final AccessWidth width)
    extends ComputeOp
    implements LaneOp;

/// The values of [function] that have lanes.
Set<ValueId> lanesOf(LirFunction function) {
  final lanes = {
    for (final block in function.blocks)
      for (final (id, op) in block.definitions)
        if (op is LaneOp) id,
  };
  return function.passedOn(lanes);
}
