import 'ssa.dart';

/// Every value is a 64-bit machine word. A comparison gives one or zero.
typedef LirFunction = FunctionBody<WordOp>;

sealed class WordOp();

final class ConstI64(final int bits) extends WordOp;

final class CopyI64(final ValueId value) extends WordOp;

final class SignedI64ToF64(final ValueId value) extends WordOp;

final class SqrtF64(final ValueId value) extends WordOp;

/// The low 32 bits of [value], extended with zeroes to a word.
final class ZeroExtendI32(final ValueId value) extends WordOp;

/// The low 32 bits interpreted as a signed integer.
final class SignExtendI32(final ValueId value) extends WordOp;

final class AddI64(final ValueId left, final ValueId right) extends WordOp;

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

final class IsZeroI64(final ValueId value) extends WordOp;

/// The address of [bytes] bytes in this invocation's frame.
final class StackSpace(final int bytes) extends WordOp;

final class DataAddress(final String symbol) extends WordOp;

enum AccessWidth(final int bytes) {
  byte(1),
  word32(4),
  word(8),
}

final class LoadWord(
  final ValueId address,
  final AccessWidth width, [
  final int offset = 0,
]) extends WordOp;

final class StoreWord(
  final ValueId address,
  final ValueId value,
  final AccessWidth width, [
  final int offset = 0,
]) extends WordOp;

final class CallAddress(final ValueId address, Iterable<ValueId> arguments)
    extends WordOp {
  final List<ValueId> arguments = .unmodifiable(arguments);
}

final class SignedLessI64(final ValueId left, final ValueId right)
    extends WordOp;

/// [ifTrue] where [condition] is not zero, and otherwise [ifFalse].
final class SelectI64(
  final ValueId condition,
  final ValueId ifTrue,
  final ValueId ifFalse,
) extends WordOp;

/// Calls the function of [target] with the platform's C convention.
final class CallDirect(
  final Declaration target,
  Iterable<ValueId> arguments, {
  final CallSignature signature = const CallSignature(),
}) extends WordOp {
  final List<ValueId> arguments = .unmodifiable(arguments);
}

/// The operands of [operation], in order.
List<ValueId> operandsOf(WordOp operation) => switch (operation) {
  ConstI64() || StackSpace() || DataAddress() => const [],
  CopyI64(:final value) ||
  SignedI64ToF64(:final value) ||
  SqrtF64(:final value) ||
  ZeroExtendI32(:final value) ||
  SignExtendI32(:final value) ||
  IsZeroI64(:final value) => [value],
  AddI64(:final left, :final right) ||
  SubI64(:final left, :final right) ||
  MulI64(:final left, :final right) ||
  UnsignedDivideI64(:final left, :final right) ||
  SignedLessI64(:final left, :final right) => [left, right],
  SubProductI64(:final from, :final left, :final right) => [from, left, right],
  LoadWord(:final address) => [address],
  StoreWord(:final address, :final value) => [address, value],
  CallAddress(:final address, :final arguments) => [address, ...arguments],
  SelectI64(:final condition, :final ifTrue, :final ifFalse) => [
    condition,
    ifTrue,
    ifFalse,
  ],
  CallDirect(:final arguments) => arguments,
};
