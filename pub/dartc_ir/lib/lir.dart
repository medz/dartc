/// Operations on machine words, which each backend can select instructions for.
library;

import 'ssa.dart';

export 'ssa.dart' show AccessWidth, LaneArithmetic, LaneShift;

part 'src/lane_words.dart';

/// Every value is a 64-bit machine word, except that a [LaneOp] makes sixteen
/// bytes. A comparison gives one or zero.
typedef LirFunction = FunctionBody<WordOp>;

sealed class WordOp() implements Operation {
  /// None, since code has only symbols for them.
  @override
  List<Declaration> get callees => const [];

  @override
  Trait? get trait => null;

  @override
  List<ValueId> get inputs => switch (this) {
    ConstI64() ||
    StackSpace() ||
    StackArguments() ||
    DataAddress() ||
    ThreadPointer() ||
    FrameAddress() => const [],
    Prefetch(address: final value) ||
    RetainReference(:final value) ||
    CopyI64(:final value) ||
    RepeatLane(:final value) ||
    LaneWord(:final value) ||
    LaneSigns(:final value) ||
    RootLanes(:final value) ||
    WidenLanes(:final value) ||
    NarrowLanes(:final value) ||
    HighLanes(:final value) ||
    SumHalves(:final value) ||
    SignedI64ToF64(:final value) ||
    ConvertFloat(:final value) ||
    SqrtF64(:final value) ||
    RoundF64(:final value) ||
    F64ToSignedI64(:final value) ||
    RotateRightI64(:final value) ||
    RotateRightI32(:final value) ||
    ShiftRightI64(:final value) ||
    PopulationI64(:final value) ||
    CountZerosI64(:final value) ||
    SwapBytesI64(:final value) ||
    SwapLanes(:final value) ||
    SwapIsolate(:final value) ||
    ZeroExtendI32(:final value) ||
    SignExtendI32(:final value) => value.asList,
    ResultLane(:final call) => call.asList,
    BinaryF64(:final left, :final right) ||
    BinaryLanes(:final left, :final right) ||
    JoinWords(:final left, :final right) ||
    ShuffleLanes(:final left, :final right) ||
    ShiftLanes(value: final left, count: final right) ||
    ShiftRightByI64(:final left, :final right) ||
    MultiplyHighI64(:final left, :final right) ||
    AddI64(:final left, :final right) ||
    ShiftLeftI64(:final left, :final right) ||
    OrI64(:final left, :final right) ||
    XorI64(:final left, :final right) ||
    AndI64(:final left, :final right) ||
    SubI64(:final left, :final right) ||
    MulI64(:final left, :final right) ||
    DivideI64(:final left, :final right) ||
    Comparison(:final left, :final right) => [left, right],
    ProductF64(:final left, :final right, :final term) => [left, right, term],
    SubProductI64(:final from, :final left, :final right) => [
      from,
      left,
      right,
    ],
    LoadAcquire32(:final address) ||
    TryLock32(:final address) ||
    ReleaseLock32(:final address) ||
    AcquireWord(:final address) ||
    LoadWord(:final address) ||
    LoadLanes(:final address) ||
    LoadReference(:final address) => address.asList,
    ReleaseWord(:final address, :final value) ||
    StoreLanes(:final address, :final value) ||
    StoreWord(:final address, :final value) => [address, value],
    CallAddress(:final address, :final arguments) => [address, ...arguments],
    SelectI64(:final condition, :final ifTrue, :final ifFalse) ||
    SelectLanes(
      :final condition,
      :final ifTrue,
      :final ifFalse,
    ) => [condition, ifTrue, ifFalse],
    CallDirect(:final arguments) => arguments,
  };

  @override
  Effects get effects => switch (this) {
    StackSpace() => .local,
    ComputeOp() => .none,
    LoadWord() ||
    LoadLanes() ||
    LoadReference() => const Effects(reads: MemoryKind.values),
    StoreWord() ||
    StoreLanes() ||
    ReleaseWord() => const Effects(writes: MemoryKind.values, result: .none),
    // Another processor may have written since the last access, or the words
    // are others.
    AcquireWord() ||
    LoadAcquire32() ||
    TryLock32() ||
    ReleaseLock32() ||
    SwapIsolate() => const Effects(
      reads: MemoryKind.values,
      writes: MemoryKind.values,
    ),
    Prefetch() || RetainReference() => const Effects(result: .none),
    CallOp(collects: true) => const Effects.call(),
    CallOp() => const Effects.call(collects: false),
  };
}

/// Computes a word from its inputs and nothing else.
sealed class ComputeOp() extends WordOp;

final class ConstI64(final int bits) extends ComputeOp;

final class CopyI64(final ValueId value) extends ComputeOp;

final class SignedI64ToF64(final ValueId value) extends ComputeOp;

/// Convert between Dart double and native single precision, rounding only
/// when writing a float. A single occupies the low 32 bits of a SIMD lane.
final class ConvertFloat(final ValueId value, {required final bool narrow})
    extends ComputeOp;

final class SqrtF64(final ValueId value) extends ComputeOp;

/// The nearest whole number in one [direction], with the sign of [value].
final class RoundF64(final Rounding direction, final ValueId value)
    extends ComputeOp;

/// The nearest whole number in one [direction], or the nearest word if that is
/// out of range. Which word a NaN gives depends on the target.
final class F64ToSignedI64(final Rounding direction, final ValueId value)
    extends ComputeOp;

/// Zero if either is a NaN.
sealed class CompareF64(super.left, super.right) extends Comparison;

final class EqualF64(super.left, super.right) extends CompareF64;

/// One when [left] is less than [right], or also when they are equal if
/// [orEqual].
final class LessF64(super.left, super.right, {final bool orEqual = false})
    extends CompareF64;

final class BinaryF64(
  final FloatArithmetic operation,
  final ValueId left,
  final ValueId right,
) extends ComputeOp;

final class ProductF64(
  final ProductMode mode,
  final ValueId left,
  final ValueId right,
  final ValueId term,
) extends ComputeOp;

/// Rotate the bits of a word by a constant distance in [0, 63].
final class RotateRightI64(final ValueId value, final int bits)
    extends ComputeOp {
  this : assert(bits >= 0 && bits < 64);
}

/// Rotate the low 32 bits of a word by a constant distance in [1, 31], below
/// zero bits.
final class RotateRightI32(final ValueId value, final int bits)
    extends ComputeOp {
  this : assert(bits > 0 && bits < 32);
}

/// Shift right by a constant distance in [1, 63], copying the sign bit when
/// [signed] and otherwise filling with zeroes.
final class ShiftRightI64(
  final ValueId value,
  final int bits, {
  final bool signed = false,
}) extends ComputeOp {
  this : assert(bits > 0 && bits < 64);
}

/// The number of set bits in the word.
final class PopulationI64(final ValueId value) extends ComputeOp;

/// The low bytes of [value], as many as [width] has, in the other order below
/// zero bits.
final class SwapBytesI64(final ValueId value, final AccessWidth width)
    extends ComputeOp;

/// Count consecutive zeros from either end of the word, 64 for zero.
final class CountZerosI64(final ValueId value, {final bool trailing = false})
    extends ComputeOp;

/// The low 32 bits of [value], extended with zeroes to a word.
final class ZeroExtendI32(final ValueId value) extends ComputeOp;

/// The low 32 bits interpreted as a signed integer.
final class SignExtendI32(final ValueId value) extends ComputeOp;

final class OrI64(final ValueId left, final ValueId right) extends ComputeOp;

final class XorI64(final ValueId left, final ValueId right) extends ComputeOp;

final class AndI64(final ValueId left, final ValueId right) extends ComputeOp;

/// Shift by the low six bits of the count, discarding overflow.
final class ShiftLeftI64(final ValueId left, final ValueId right)
    extends ComputeOp;

/// Shift right by the low six bits of the count, copying the sign bit when
/// [signed] and otherwise filling with zeroes.
final class ShiftRightByI64(
  final ValueId left,
  final ValueId right, {
  required final bool signed,
}) extends ComputeOp;

final class AddI64(final ValueId left, final ValueId right) extends ComputeOp;

/// A complete object's start within an allocation grant. Unlike an
/// arbitrary byte offset this sum can be a live root at a later call.
final class ObjectAddress(super.left, super.right) extends AddI64;

final class SubI64(final ValueId left, final ValueId right) extends ComputeOp;

final class MulI64(final ValueId left, final ValueId right) extends ComputeOp;

/// The upper word of the product of two words, which are [signed] or not.
final class MultiplyHighI64(
  final ValueId left,
  final ValueId right, {
  final bool signed = false,
}) extends ComputeOp;

sealed class DivideI64(final ValueId left, final ValueId right)
    extends ComputeOp;

final class UnsignedDivideI64(super.left, super.right) extends DivideI64;

/// The quotient is rounded toward zero. No divisor is zero or minus one.
final class SignedDivideI64(super.left, super.right) extends DivideI64;

/// [from] minus the product of [left] and [right].
final class SubProductI64(
  final ValueId from,
  final ValueId left,
  final ValueId right,
) extends ComputeOp;

/// One when the comparison holds, otherwise zero.
sealed class Comparison(final ValueId left, final ValueId right)
    extends ComputeOp;

sealed class CompareI64(super.left, super.right) extends Comparison;

final class EqualI64(super.left, super.right) extends CompareI64;

final class SignedLessI64(super.left, super.right) extends CompareI64;

final class UnsignedLessI64(super.left, super.right) extends CompareI64;

/// Whether both words are not zero, or where [any] at least one. [negated]
/// asks whether [left] is zero instead.
final class JoinedTest(
  super.left,
  super.right, {
  required final bool any,
  required final bool negated,
}) extends Comparison;

/// The address of [bytes] bytes in this invocation's frame. The collector
/// follows the references at the offsets [traced] at the calls that come after
/// this on every path.
final class StackSpace(final int bytes, {final List<int> traced = const []})
    extends ComputeOp;

/// Replace the aligned 32-bit word at [address] with one only if it is
/// zero, as one atomic access with acquire ordering. Its value is the word
/// found there, zero extended: zero when this access took the lock.
final class TryLock32(final ValueId address) extends WordOp;

/// Subtract one from the aligned 32-bit word at [address] as one atomic
/// access with release ordering. Its value is the word left there, zero
/// extended: zero when the lock it released had no contender.
final class ReleaseLock32(final ValueId address) extends WordOp;

/// The first stack argument in the caller's or this frame's outgoing area.
final class StackArguments({final int outgoing = 0}) extends ComputeOp;

/// The address of [symbol].
final class DataAddress(final String symbol) extends ComputeOp;

/// The frame record of this invocation: the caller's frame record and the
/// return address. Using it requires a frame even in a leaf.
final class FrameAddress() extends ComputeOp;

/// The System V thread pointer. Distinct for concurrently live threads.
final class ThreadPointer() extends ComputeOp;

/// Makes [value] the block that holds what this isolate has for itself, and
/// gives the one before.
final class SwapIsolate(final ValueId value) extends WordOp;

/// Read a naturally aligned native word with acquire ordering.
final class AcquireWord(final ValueId address) extends WordOp;

/// Publish a naturally aligned native word with release ordering.
final class ReleaseWord(final ValueId address, final ValueId value)
    extends WordOp;

final class LoadWord(
  final ValueId address,
  final AccessWidth width, [
  final int offset = 0,
]) extends WordOp;

/// An aligned atomic 32-bit read, zero extended. Even a read whose value
/// is discarded orders subsequent memory operations after the acquire.
final class LoadAcquire32(final ValueId address) extends WordOp;

/// Loads a word that holds a heap reference or null.
final class LoadReference(final ValueId address, [final int offset = 0])
    extends WordOp;

/// Brings the line of the cache that holds [address] near, ahead of its first
/// read. No program can observe it.
final class Prefetch(final ValueId address) extends WordOp;

/// A use for live ranges and stack maps. It issues no instruction.
final class RetainReference(final ValueId value) extends WordOp;

final class StoreWord(
  final ValueId address,
  final ValueId value,
  final AccessWidth width, [
  final int offset = 0,
]) extends WordOp;

/// One word of an unpublished allocation. Its owner has exclusive
/// access until initialization finishes, so adjacent stores can join.
final class InitializeWord(ValueId address, ValueId value, [int offset = 0])
    extends StoreWord {
  this : super(address, value, .word, offset);
}

/// A call with the platform's C convention. One that [collects] can run the
/// collector before it returns.
sealed class CallOp(
  Iterable<ValueId> arguments, {
  final bool collects = false,

  /// Where the call stands, in a program that records traces.
  final SourceLine? line,
}) extends WordOp {
  final List<ValueId> arguments = lasting(arguments);
}

/// The result at [index] of [call], which counts as the first. The lanes a
/// caller reads follow the call at once.
final class ResultLane(final ValueId call, final int index) extends ComputeOp;

/// Calls the function at [address], a Dart one or by [abi] one of C. A call
/// [through] another function gives that the [address] instead, in a
/// register that no convention of C uses.
final class CallAddress(
  final ValueId address,
  super.arguments, {
  final CallSignature? abi,
  // Such a function of C is also told which registers have doubles.
  final bool variadic = false,
  final Declaration? through,
  super.collects,
  super.line,
}) extends CallOp;

/// [ifTrue] where [condition] is not zero, and otherwise [ifFalse].
final class SelectI64(
  final ValueId condition,
  final ValueId ifTrue,
  final ValueId ifFalse,
) extends ComputeOp;

/// Calls the function of [target] with the platform's C convention. A call
/// that [collects] can run the collector before it returns.
final class CallDirect(
  final Declaration target,
  super.arguments, {
  final CallSignature signature = const CallSignature(),
  super.collects,
  // Preserved word registers a stack walk needs in memory, by ABI
  // index. Null requests the complete bank.
  final Set<int>? capture = const {},
  super.line,
}) extends CallOp;
