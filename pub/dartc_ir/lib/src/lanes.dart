part of '../mir.dart';

/// Computes on sixteen bytes at a time. Only these operations and [WriteSpan]
/// read such lanes. A call, an object and a suspension take the two halves,
/// each of which is a word with the bits of a double.
sealed class LanesOp() extends ScalarOp;

/// The lower half of [lanes] or, at [index] one, the upper one.
final class HalfOf(final ValueId lanes, final int index) extends LanesOp;

/// The square root of each floating lane.
final class LanesRoot(final AccessWidth width, final ValueId lanes)
    extends LanesOp;

/// The highest bit of each lane, that of the first one lowest in an int.
final class SignsOf(final AccessWidth width, final ValueId lanes)
    extends LanesOp;

/// The lower or [upper] two of four numbers of 32 bits, as doubles.
final class DoublesOf(final ValueId singles, {required final bool upper})
    extends LanesOp;

/// Two doubles rounded to 32 bits in the lower half, and zeros above.
final class SinglesOf(final ValueId doubles) extends LanesOp;

/// Shifts four lanes by [count], which is below 32.
final class ShiftedLanes(
  final LaneShift shift,
  final ValueId lanes,
  final ValueId count,
) extends LanesOp;

/// The bits of [yes] where [mask] has ones, and else those of [no].
final class ChosenLanes(final ValueId mask, final ValueId yes, final ValueId no)
    extends LanesOp;

/// Two of the four lanes of [left] and then two of [right], which pairs of
/// bits in [order] number from the lowest on.
final class ShuffledLanes(
  final ValueId left,
  final ValueId right,
  final ValueId order,
) extends LanesOp;

/// Lanes from their lower half [left] and their upper half [right].
final class JoinedHalves(super.left, super.right) extends BinaryWord;

/// Computes each lane from the same lane of [left] and [right].
final class LanesArithmetic(
  final LaneArithmetic operation,
  final AccessWidth width,
  super.left,
  super.right,
) extends BinaryWord;

extension FunctionLanes on MirFunction {
  /// The values of sixteen bytes.
  Set<ValueId> get lanes => passedOn({
    for (final block in blocks)
      for (final (id, op) in block.definitions)
        if (switch (op) {
          HalfOf() || SignsOf() => false,
          ReadSpan(:final bytes) => bytes == laneBytes,
          _ => op is LanesOp || op is JoinedHalves || op is LanesArithmetic,
        })
          id,
  });
}
