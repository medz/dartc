import 'ssa.dart';

/// Every value is a 64-bit machine word. A comparison gives one or zero.
typedef LirFunction = FunctionBody<WordOp>;

sealed class WordOp();

final class ConstI64(final int bits) extends WordOp;

final class CopyI64(final ValueId value) extends WordOp;

final class SignedI64ToF64(final ValueId value) extends WordOp;

/// Convert between Dart double and native single precision, rounding only
/// when writing a float. A single occupies the low 32 bits of a SIMD lane.
final class ConvertFloat(final ValueId value, {required final bool narrow})
    extends WordOp;

final class SqrtF64(final ValueId value) extends WordOp;

/// Scalar binary64 arithmetic. Each operation rounds separately, including
/// a product whose result is added to another value.
enum FloatArithmetic() {
  add,
  subtract,
  multiply,
  divide,
}

final class BinaryF64(
  final FloatArithmetic operation,
  final ValueId left,
  final ValueId right,
) extends WordOp;

/// Internal arithmetic with an explicit rounding contract. Ordinary
/// Dart operations continue to use [BinaryF64] for each step.
enum ProductMode() {
  /// term + left * right. An approximation polynomial may permit
  /// either a fused operation or the two separately rounded operations.
  accumulate,

  /// left * right - term, where term is the rounded product. The
  /// factors are reduced so that their split products stay in range.
  residual,

  /// term - left * right after a division or square root. The rounded
  /// product and term are close enough for their subtraction to be exact.
  correction,
}

final class ProductF64(
  final ProductMode mode,
  final ValueId left,
  final ValueId right,
  final ValueId term,
) extends WordOp;

/// Rotate the bits of a word by a constant distance in [0, 63].
final class RotateRightI64(final ValueId value, final int bits) extends WordOp {
  this : assert(bits >= 0 && bits < 64);
}

/// Shift right by a constant distance in [1, 63], copying the sign bit when
/// [signed] and otherwise filling with zeroes.
final class ShiftRightI64(
  final ValueId value,
  final int bits, {
  final bool signed = false,
}) extends WordOp {
  this : assert(bits > 0 && bits < 64);
}

/// The number of set bits in the word.
final class PopulationI64(final ValueId value) extends WordOp;

/// Count consecutive zeros from either end of the word, 64 for zero.
final class CountZerosI64(final ValueId value, {final bool trailing = false})
    extends WordOp;

/// The low 32 bits of [value], extended with zeroes to a word.
final class ZeroExtendI32(final ValueId value) extends WordOp;

/// The low 32 bits interpreted as a signed integer.
final class SignExtendI32(final ValueId value) extends WordOp;

final class OrI64(final ValueId left, final ValueId right) extends WordOp;

final class XorI64(final ValueId left, final ValueId right) extends WordOp;

final class AndI64(final ValueId left, final ValueId right) extends WordOp;

/// Shift by the low six bits of the count, discarding overflow.
final class ShiftLeftI64(final ValueId left, final ValueId right)
    extends WordOp;

final class AddI64(final ValueId left, final ValueId right) extends WordOp;

/// A complete object's start within an allocation grant. Unlike an
/// arbitrary byte offset this sum can be a live root at a later call.
final class ObjectAddress(super.left, super.right) extends AddI64;

final class SubI64(final ValueId left, final ValueId right) extends WordOp;

final class MulI64(final ValueId left, final ValueId right) extends WordOp;

final class UnsignedDivideI64(final ValueId left, final ValueId right)
    extends WordOp;

/// [from] minus the product of [left] and [right].
final class SubProductI64(
  final ValueId from,
  final ValueId left,
  final ValueId right,
) extends WordOp;

/// One when the comparison holds, otherwise zero.
sealed class CompareI64(final ValueId left, final ValueId right) extends WordOp;

final class EqualI64(super.left, super.right) extends CompareI64;

final class SignedLessI64(super.left, super.right) extends CompareI64;

final class UnsignedLessI64(super.left, super.right) extends CompareI64;

/// The address of [bytes] bytes in this invocation's frame.
final class StackSpace(final int bytes) extends WordOp;

/// The first stack argument in the caller's or this frame's outgoing area.
final class StackArguments({final int outgoing = 0}) extends WordOp;

/// The address of [symbol].
final class DataAddress(final String symbol) extends WordOp;

/// The frame record of this invocation: the caller's frame record and the
/// return address. Using it requires a frame even in a leaf.
final class FrameAddress() extends WordOp;

/// The System V thread pointer. Distinct for concurrently live threads.
final class ThreadPointer() extends WordOp;

/// Read a naturally aligned native word with acquire ordering.
final class AcquireWord(final ValueId address) extends WordOp;

/// Publish a naturally aligned native word with release ordering.
final class ReleaseWord(final ValueId address, final ValueId value)
    extends WordOp;

/// Hint that the processor is retrying a short synchronization operation.
final class SpinHint() extends WordOp;

/// Replace the aligned 32-bit word at [address] with one only if it is
/// zero, as one atomic access with acquire ordering. Its value is the word
/// found there, zero extended: zero when this access took the lock.
final class TryLock32(final ValueId address) extends WordOp;

/// Subtract one from the aligned 32-bit word at [address] as one atomic
/// access with release ordering. Its value is the word left there, zero
/// extended: zero when the lock it released had no contender.
final class ReleaseLock32(final ValueId address) extends WordOp;

enum AccessWidth(final int bytes) {
  byte(1),
  half(2),
  word32(4),
  word(8),
}

final class LoadWord(
  final ValueId address,
  final AccessWidth width, [
  final int offset = 0,
]) extends WordOp;

/// An aligned atomic 32-bit read, zero extended. Even a read whose value
/// is discarded orders subsequent memory operations after the acquire.
final class LoadAcquire32(final ValueId address) extends WordOp;

/// Read all eight binary64 bytes into the floating-point register bank.
final class LoadF64(final ValueId address, [final int offset = 0])
    extends WordOp;

/// Loads a word that holds a heap reference or null.
final class LoadReference(final ValueId address, [final int offset = 0])
    extends WordOp;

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

/// Calls the function at [address]. A call that [collects] can run the
/// collector before it returns.
final class CallAddress(
  final ValueId address,
  Iterable<ValueId> arguments, {
  final CallSignature? abi,
  final ValueId? destination,
  final bool collects = false,
}) extends WordOp {
  final List<ValueId> arguments = .unmodifiable(arguments);
}

/// [ifTrue] where [condition] is not zero, and otherwise [ifFalse].
final class SelectI64(
  final ValueId condition,
  final ValueId ifTrue,
  final ValueId ifFalse,
) extends WordOp;

/// Calls the function of [target] with the platform's C convention. A call
/// that [collects] can run the collector before it returns.
final class CallDirect(
  final Declaration target,
  Iterable<ValueId> arguments, {
  final CallSignature signature = const CallSignature(),
  final bool collects = false,
  // A System V variadic call also passes the number of vector registers.
  final bool variadic = false,
  // Preserved word registers a stack walk needs in memory, by ABI
  // index. Null requests the complete bank.
  final Set<int>? capture = const {},
}) extends WordOp {
  final List<ValueId> arguments = .unmodifiable(arguments);
}

/// The operands of [operation], in order.
List<ValueId> operandsOf(WordOp operation) => switch (operation) {
  ConstI64() ||
  StackSpace() ||
  StackArguments() ||
  DataAddress() ||
  SpinHint() ||
  ThreadPointer() ||
  FrameAddress() => const [],
  RetainReference(:final value) ||
  CopyI64(:final value) ||
  SignedI64ToF64(:final value) ||
  ConvertFloat(:final value) ||
  SqrtF64(:final value) ||
  RotateRightI64(:final value) ||
  ShiftRightI64(:final value) ||
  PopulationI64(:final value) ||
  CountZerosI64(:final value) ||
  ZeroExtendI32(:final value) ||
  SignExtendI32(:final value) => [value],
  BinaryF64(:final left, :final right) ||
  AddI64(:final left, :final right) ||
  ShiftLeftI64(:final left, :final right) ||
  OrI64(:final left, :final right) ||
  XorI64(:final left, :final right) ||
  AndI64(:final left, :final right) ||
  SubI64(:final left, :final right) ||
  MulI64(:final left, :final right) ||
  UnsignedDivideI64(:final left, :final right) ||
  CompareI64(:final left, :final right) => [left, right],
  ProductF64(:final left, :final right, :final term) => [left, right, term],
  SubProductI64(:final from, :final left, :final right) => [from, left, right],
  LoadAcquire32(:final address) ||
  TryLock32(:final address) ||
  ReleaseLock32(:final address) ||
  AcquireWord(:final address) ||
  LoadWord(:final address) ||
  LoadF64(:final address) ||
  LoadReference(:final address) => [address],
  ReleaseWord(:final address, :final value) ||
  StoreWord(:final address, :final value) => [address, value],
  CallAddress(:final address, :final arguments, :final destination) => [
    address,
    ...arguments,
    ?destination,
  ],
  SelectI64(:final condition, :final ifTrue, :final ifFalse) => [
    condition,
    ifTrue,
    ifFalse,
  ],
  CallDirect(:final arguments) => arguments,
};
