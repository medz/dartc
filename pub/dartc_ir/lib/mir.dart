import 'ssa.dart';

/// Operations on Dart values. An `int` is a 64-bit two's complement integer,
/// as on every native target.
typedef MirFunction = FunctionBody<MirOp>;

sealed class MirOp();

final class IntLiteral(final int value) extends MirOp;

/// The sum, wrapped to 64 bits.
final class IntAdd(final int left, final int right) extends MirOp;

final class IntLess(final int left, final int right) extends MirOp;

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
        if (operation case StaticCall(:final target)) target,
  };
}
