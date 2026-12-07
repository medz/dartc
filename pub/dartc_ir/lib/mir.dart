import 'ssa.dart';

/// Operations on Dart values. An `int` is a 64-bit two's complement integer,
/// as on every native target.
typedef MirFunction = FunctionBody<MirOp>;

sealed class MirOp();

final class IntLiteral(final int value) extends MirOp;

final class NullLiteral() extends MirOp;

final class StringLiteral(final String text) extends MirOp;

/// Converts a native Dart integer to its decimal string.
final class IntToString(final int value) extends MirOp;

final class IsNull(final int value) extends MirOp;

final class FunctionReference(final Declaration target) extends MirOp;

/// Invokes a resolved function value with positional arguments.
final class Invoke(final int function, final List<int> arguments) extends MirOp;

/// The sum, wrapped to 64 bits.
final class IntAdd(final int left, final int right) extends MirOp;

final class IntLess(final int left, final int right) extends MirOp;

final class ListLength(final int list) extends MirOp;

/// Calls a top-level function with positional arguments.
final class StaticCall(final Declaration target, Iterable<int> arguments)
    extends MirOp {
  final List<int> arguments = .unmodifiable(arguments);
}

extension MirCalls on MirFunction {
  /// The functions that this one calls.
  Iterable<Declaration> get callees => {
    for (final block in blocks)
      for (final (_, operation) in block.definitions)
        if (operation
            case StaticCall(:final target) || FunctionReference(:final target))
          target,
  };
}
