part of '../dartc_object.dart';

/// One instruction with which a function builds its frame, for a system that
/// finds callers in tables instead of frame records. Each names the distance
/// [end] from the start of the function to its end.
sealed class const FrameStep(final int end);

/// Pushes [register].
final class const PushStep(super.end, final int register) extends FrameStep;

/// Moves the stack pointer down by [bytes].
final class const AllocateStep(super.end, final int bytes) extends FrameStep;

/// Saves all bits of the vector [register] at [offset] above the final stack
/// pointer.
final class const VectorStep(super.end, final int register, final int offset)
    extends FrameStep;

/// The code from [start] to [end], entered through [steps]. The last of them
/// leaves the stack pointer where it stays until the function returns.
final class const CodeFrame(
  final int start,
  final int end,
  final List<FrameStep> steps,
) {
  CodeFrame at(int offset) => CodeFrame(start + offset, end + offset, steps);
}
