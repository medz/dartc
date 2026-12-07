import 'ssa.dart';

/// Every value is a 64-bit machine word. A comparison gives one or zero.
typedef LirFunction = FunctionBody<WordOp>;

sealed class WordOp();

final class ConstI64(final int bits) extends WordOp;

final class AddI64(final int left, final int right) extends WordOp;

final class SignedLessI64(final int left, final int right) extends WordOp;

/// [ifTrue] where [condition] is not zero, and otherwise [ifFalse].
final class SelectI64(final int condition, final int ifTrue, final int ifFalse)
    extends WordOp;

/// Calls the function of [target] with the platform's C convention.
final class CallI64(final Declaration target, Iterable<int> arguments)
    extends WordOp {
  final List<int> arguments = .unmodifiable(arguments);
}
