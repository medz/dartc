part of '../mir.dart';

/// Computes a raw word from raw words and nothing else.
sealed class ScalarOp() extends MirOp {
  @override
  ScalarOp withInputs(ValueId Function(ValueId) use) => switch (this) {
    IntLiteral() || NullLiteral() => this,
    IntToDouble o => IntToDouble(use(o.value)),
    DoubleSqrt o => DoubleSqrt(use(o.value)),
    IsNull o => IsNull(use(o.value)),
    NumericCall o => NumericCall(o.function, o.arguments.map(use)),
    IntAdd o => IntAdd(use(o.left), use(o.right)),
    IntSubtract o => IntSubtract(use(o.left), use(o.right)),
    IntMultiply o => IntMultiply(use(o.left), use(o.right)),
    IntAnd o => IntAnd(use(o.left), use(o.right)),
    IntModulo o => IntModulo(use(o.left), use(o.right)),
    IntQuotient o => IntQuotient(use(o.left), use(o.right)),
    IntShiftLeft o => IntShiftLeft(use(o.left), use(o.right)),
    IntLess o => IntLess(use(o.left), use(o.right)),
    IntBelow o => IntBelow(use(o.left), use(o.right)),
    WordEquals o => WordEquals(use(o.left), use(o.right)),
    DoubleArithmetic o => DoubleArithmetic(
      o.operation,
      use(o.left),
      use(o.right),
    ),
    DoubleEquals o => DoubleEquals(use(o.left), use(o.right)),
    IntDoubleEquals o => IntDoubleEquals(use(o.left), use(o.right)),
  };

  @override
  Effects get effects => .none;
}

final class IntLiteral(final int value) extends ScalarOp;

final class NullLiteral() extends ScalarOp;

final class IntToDouble(final ValueId value) extends ScalarOp;

final class NumericCall(final NumericFunction function, Iterable<ValueId> args)
    extends ScalarOp {
  final List<ValueId> arguments = .unmodifiable(args);
  this : assert(args.length == function.arity);
}

/// The square root of a double under the dart:math contract.
final class DoubleSqrt(final ValueId value) extends ScalarOp;

final class IsNull(final ValueId value) extends ScalarOp;

sealed class BinaryWord(final ValueId left, final ValueId right)
    extends ScalarOp {
  /// Which function of its operands this is. Two operations with equal ones
  /// give the same word for the same operands.
  Object get function => runtimeType;
}

/// The sum, wrapped to 64 bits.
final class IntAdd(super.left, super.right) extends BinaryWord;

final class IntSubtract(super.left, super.right) extends BinaryWord;

final class IntMultiply(super.left, super.right) extends BinaryWord;

final class IntAnd(super.left, super.right) extends BinaryWord;

/// One operation of binary64 arithmetic, rounded to nearest.
final class DoubleArithmetic(
  final FloatArithmetic operation,
  super.left,
  super.right,
) extends BinaryWord {
  @override
  Object get function => operation;
}

final class DoubleEquals(super.left, super.right) extends BinaryWord;

final class IntDoubleEquals(super.left, super.right) extends BinaryWord;

/// Euclidean remainder. The divisor has been proved strictly positive.
final class IntModulo(super.left, super.right) extends BinaryWord;

/// Integer quotient rounded toward zero, with a strictly positive divisor.
final class IntQuotient(super.left, super.right) extends BinaryWord;

/// A checked, nonnegative count. Shifting out all bits yields zero.
final class IntShiftLeft(super.left, super.right) extends BinaryWord;

final class IntLess(super.left, super.right) extends BinaryWord;

/// Unsigned comparison. A negative index exceeds every valid length.
final class IntBelow(super.left, super.right) extends BinaryWord;

/// Identity of two references, or equality of two unboxed scalar words.
final class WordEquals(super.left, super.right) extends BinaryWord;
