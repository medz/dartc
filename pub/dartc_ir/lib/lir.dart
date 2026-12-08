import 'ssa.dart';

/// Every value is a 64-bit machine word. A comparison gives one or zero.
typedef LirFunction = FunctionBody<WordOp>;

sealed class WordOp();

final class ConstI64(final int bits) extends WordOp;

final class CopyI64(final int value) extends WordOp;

/// The low 32 bits of [value], extended with zeroes to a word.
final class ZeroExtendI32(final int value) extends WordOp;

/// The low 32 bits interpreted as a signed integer.
final class SignExtendI32(final int value) extends WordOp;

final class AddI64(final int left, final int right) extends WordOp;

final class SubI64(final int left, final int right) extends WordOp;

final class UnsignedDivideI64(final int left, final int right) extends WordOp;

/// [from] minus the product of [left] and [right].
final class SubProductI64(final int from, final int left, final int right)
    extends WordOp;

final class IsZeroI64(final int value) extends WordOp;

/// The address of [bytes] bytes in this invocation's frame.
final class StackSpace(final int bytes) extends WordOp;

final class DataAddress(final String symbol) extends WordOp;

/// The current isolate's data pointer supplied by a mixed Dart caller.
final class IsolateAddress() extends WordOp;

enum AccessWidth(final int bytes) {
  byte(1),
  word32(4),
  word(8),
}

/// An aligned word read at a cross-thread admission point.
final class LoadAcquireWord(final int address) extends WordOp;

final class LoadWord(
  final int address,
  final AccessWidth width, [
  final int offset = 0,
]) extends WordOp;

final class StoreWord(
  final int address,
  final int value,
  final AccessWidth width, [
  final int offset = 0,
]) extends WordOp;

final class CallAddress(final int address, final List<int> arguments)
    extends WordOp;

final class SignedLessI64(final int left, final int right) extends WordOp;

/// [ifTrue] where [condition] is not zero, and otherwise [ifFalse].
final class SelectI64(final int condition, final int ifTrue, final int ifFalse)
    extends WordOp;

/// Calls the function of [target] with the platform's C convention.
final class CallI64(final Declaration target, Iterable<int> arguments)
    extends WordOp {
  final List<int> arguments = .unmodifiable(arguments);
}
