part of '../mir.dart';

/// Computes a raw word, or lanes, from such values and nothing else.
sealed class ScalarOp() extends MirOp {
  @override
  ScalarOp _reading(ValueId Function(ValueId) use) => switch (this) {
    IntLiteral() || NullLiteral() || Uncaught() => this,
    IntToDouble o => IntToDouble(use(o.value)),
    DoubleToInt o => DoubleToInt(o.direction, use(o.value)),
    DoubleRound o => DoubleRound(o.direction, use(o.value)),
    DoubleToSingle o => DoubleToSingle(use(o.value)),
    SingleToDouble o => SingleToDouble(use(o.value)),
    BitCount o => BitCount(o.of, use(o.value)),
    SwapBytes o => SwapBytes(o.bytes, use(o.value)),
    DoubleSqrt o => DoubleSqrt(use(o.value)),
    DoubleProduct o => DoubleProduct(
      o.mode,
      use(o.left),
      use(o.right),
      use(o.term),
    ),
    IsNull o => IsNull(use(o.value)),
    IntAdd o => IntAdd(use(o.left), use(o.right)),
    IntSubtract o => IntSubtract(use(o.left), use(o.right)),
    IntMultiply o => IntMultiply(use(o.left), use(o.right)),
    IntAnd o => IntAnd(use(o.left), use(o.right)),
    IntOr o => IntOr(use(o.left), use(o.right)),
    IntXor o => IntXor(use(o.left), use(o.right)),
    IntMultiplyHigh o => IntMultiplyHigh(
      use(o.left),
      use(o.right),
      signed: o.signed,
    ),
    IntCarry o => IntCarry(use(o.left), use(o.right)),
    IntModulo o => IntModulo(use(o.left), use(o.right), natural: o.natural),
    IntQuotient o => IntQuotient(use(o.left), use(o.right), natural: o.natural),
    IntShiftLeft o => IntShiftLeft(use(o.left), use(o.right)),
    IntShiftRight o => IntShiftRight(
      use(o.left),
      use(o.right),
      signed: o.signed,
    ),
    IntRotateRight32 o => IntRotateRight32(use(o.left), use(o.right)),
    IntLess o => IntLess(use(o.left), use(o.right)),
    IntBelow o => IntBelow(use(o.left), use(o.right)),
    WordEquals o => WordEquals(use(o.left), use(o.right)),
    DoubleArithmetic o => DoubleArithmetic(
      o.operation,
      use(o.left),
      use(o.right),
    ),
    DoubleLess o => DoubleLess(use(o.left), use(o.right), orEqual: o.orEqual),
    DoubleEquals o => DoubleEquals(use(o.left), use(o.right)),
    IntDoubleEquals o => IntDoubleEquals(use(o.left), use(o.right)),
    JoinedHalves o => JoinedHalves(use(o.left), use(o.right)),
    LanesArithmetic o => LanesArithmetic(
      o.operation,
      o.width,
      use(o.left),
      use(o.right),
    ),
    HalfOf o => HalfOf(use(o.lanes), o.index),
    LanesRoot o => LanesRoot(o.width, use(o.lanes)),
    SignsOf o => SignsOf(o.width, use(o.lanes)),
    DoublesOf o => DoublesOf(use(o.singles), upper: o.upper),
    SinglesOf o => SinglesOf(use(o.doubles)),
    ShiftedLanes o => ShiftedLanes(o.shift, use(o.lanes), use(o.count)),
    ChosenLanes o => ChosenLanes(use(o.mask), use(o.yes), use(o.no)),
    ShuffledLanes o => ShuffledLanes(use(o.left), use(o.right), use(o.order)),
  };

  @override
  Object get form => switch (this) {
    IntLiteral(:final value) => (IntLiteral, value),
    DoubleRound(:final direction) => (DoubleRound, direction),
    DoubleToInt(:final direction) => (DoubleToInt, direction),
    BitCount(:final of) => (BitCount, of),
    SwapBytes(:final bytes) => (SwapBytes, bytes),
    DoubleProduct(:final mode) => (DoubleProduct, mode),
    DoubleArithmetic(:final operation) => (DoubleArithmetic, operation),
    DoubleLess(:final orEqual) => (DoubleLess, orEqual),
    LanesArithmetic(:final operation, :final width) => (operation, width),
    HalfOf(:final index) => (HalfOf, index),
    LanesRoot(:final width) => (LanesRoot, width),
    SignsOf(:final width) => (SignsOf, width),
    DoublesOf(:final upper) => (DoublesOf, upper),
    ShiftedLanes(:final shift) => (ShiftedLanes, shift),
    IntShiftRight(:final signed) => (IntShiftRight, signed),
    IntMultiplyHigh(:final signed) => (IntMultiplyHigh, signed),
    IntModulo(:final natural) => (IntModulo, natural),
    IntQuotient(:final natural) => (IntQuotient, natural),
    NullLiteral() ||
    Uncaught() ||
    IntToDouble() ||
    DoubleToSingle() ||
    SingleToDouble() ||
    DoubleSqrt() ||
    IsNull() ||
    SinglesOf() ||
    ChosenLanes() ||
    ShuffledLanes() ||
    BinaryWord() => runtimeType,
  };

  @override
  Effects get effects => .none;
}

base class IntLiteral(final int value) extends ScalarOp;

final class NullLiteral() extends ScalarOp;

/// One if nothing would catch what this body throws. Zero says nothing. The
/// first pass over the whole program decides it.
final class Uncaught() extends ScalarOp;

final class IntToDouble(final ValueId value) extends ScalarOp;

/// The nearest whole number in one [direction]. One out of range is the nearest
/// int, and a NaN gives any int.
final class DoubleToInt(final Rounding direction, final ValueId value)
    extends ScalarOp;

/// The nearest whole number in one [direction], with the sign of [value].
final class DoubleRound(final Rounding direction, final ValueId value)
    extends ScalarOp;

/// The binary32 encoding of the nearest value, in the low 32 bits.
final class DoubleToSingle(final ValueId value) extends ScalarOp;

/// The value that the low 32 bits encode in binary32.
final class SingleToDouble(final ValueId value) extends ScalarOp;

enum CountedBits() {
  leadingZeros,
  trailingZeros,
  ones,
}

/// A count of bits in the word, where all 64 can be zeros.
final class BitCount(final CountedBits of, final ValueId value)
    extends ScalarOp;

/// The low [bytes] of the word in the other order, below zero bits.
final class SwapBytes(final int bytes, final ValueId value) extends ScalarOp;

/// The square root of a double under the dart:math contract.
final class DoubleSqrt(final ValueId value) extends ScalarOp;

final class DoubleProduct(
  final ProductMode mode,
  final ValueId left,
  final ValueId right,
  final ValueId term,
) extends ScalarOp;

final class IsNull(final ValueId value) extends ScalarOp;

sealed class BinaryWord(final ValueId left, final ValueId right)
    extends ScalarOp;

/// The sum, wrapped to 64 bits.
final class IntAdd(super.left, super.right) extends BinaryWord;

final class IntSubtract(super.left, super.right) extends BinaryWord;

final class IntMultiply(super.left, super.right) extends BinaryWord;

final class IntAnd(super.left, super.right) extends BinaryWord;

final class IntOr(super.left, super.right) extends BinaryWord;

final class IntXor(super.left, super.right) extends BinaryWord;

/// The upper word of the product of two words, which are [signed] or not.
final class IntMultiplyHigh(
  super.left,
  super.right, {
  final bool signed = false,
}) extends BinaryWord;

/// One if the left word is less than the right one, both without signs, or else
/// zero. This is what a sum of 64 bits carries, where the left word is the sum
/// and the right one a term.
final class IntCarry(super.left, super.right) extends BinaryWord;

/// One operation of binary64 arithmetic, rounded to nearest.
final class DoubleArithmetic(
  final FloatArithmetic operation,
  super.left,
  super.right,
) extends BinaryWord;

/// False if an operand is a NaN.
final class DoubleLess(super.left, super.right, {final bool orEqual = false})
    extends BinaryWord;

final class DoubleEquals(super.left, super.right) extends BinaryWord;

final class IntDoubleEquals(super.left, super.right) extends BinaryWord;

/// Euclidean remainder. The divisor is the magnitude of an int other than zero.
/// The dividend is known not to be negative if [natural].
final class IntModulo(super.left, super.right, {final bool natural = false})
    extends BinaryWord;

/// The signed left word divided by the right one, which is an unsigned word
/// other than zero. The quotient is rounded toward zero. The dividend is known
/// not to be negative if [natural].
final class IntQuotient(super.left, super.right, {final bool natural = false})
    extends BinaryWord;

/// A checked, nonnegative count. Shifting out all bits yields zero.
final class IntShiftLeft(super.left, super.right) extends BinaryWord;

/// A checked, nonnegative count. Shifting out all bits leaves copies of the
/// sign if [signed], and otherwise zero.
final class IntShiftRight(super.left, super.right, {final bool signed = true})
    extends BinaryWord;

/// The low 32 bits of a word, turned to the right by a literal from 1 to 31.
/// The bits above are zero.
final class IntRotateRight32(super.left, super.right) extends BinaryWord;

final class IntLess(super.left, super.right) extends BinaryWord;

/// Unsigned comparison with a length, which is not negative. A negative index
/// exceeds every length.
final class IntBelow(super.left, super.right) extends BinaryWord;

/// Identity of two references, or equality of two unboxed scalar words.
final class WordEquals(super.left, super.right) extends BinaryWord;
