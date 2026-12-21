part of '../dartc_runtime.dart';

/// A read-only array emitted only if its owning operation is used.
final class const _Table(final String symbol, final List<double> values) {
  Uint8List bytes() {
    final data = ByteData(8 * values.length);
    for (final (i, x) in values.indexed) {
      data.setFloat64(i * 8, x, Endian.little);
    }
    return data.buffer.asUint8List();
  }
}

/// Arithmetic on binary64 values in a target function. Each operator is
/// a separate IEEE operation, including during compensated evaluation.
final class _Real(final _Numbers owner, final ValueId bits) {
  _Real _binary(FloatArithmetic op, _Real right) =>
      owner.real(owner.add(BinaryF64(op, bits, right.bits)));
  _Real operator +(_Real y) => _binary(.add, y);
  _Real operator -(_Real y) => _binary(.subtract, y);
  _Real operator *(_Real y) => _binary(.multiply, y);
  _Real operator /(_Real y) => _binary(.divide, y);
  _Real operator -() =>
      owner.real(owner.add(XorI64(bits, owner.word(0x8000000000000000))));

  _Real get absolute =>
      owner.real(owner.add(AndI64(bits, owner.word(0x7fffffffffffffff))));
  _Real get root => owner.real(owner.add(SqrtF64(bits)));

  /// Error of a product of reduced arguments, with normal partial products.
  _Real productError(_Real y, _Real product) =>
      owner.real(owner.add(ProductF64(.residual, bits, y.bits, product.bits)));

  /// Remainder after a rounded square root or quotient.
  _Real minusProduct(_Real x, _Real y) =>
      owner.real(owner.add(ProductF64(.correction, x.bits, y.bits, bits)));

  /// Accumulate a polynomial term where either rounding is admissible.
  _Real plusProduct(_Real x, _Real y) =>
      owner.real(owner.add(ProductF64(.accumulate, x.bits, y.bits, bits)));

  /// An exact two-term sum when |this| >= |y| or the first term is
  /// a multiple of the spacing at y (including a zero first term).
  (_Real, _Real) leadingSum(_Real y) {
    final h = this + y;
    return (h, y - (h - this));
  }

  (_Real, _Real) sum(_Real y) {
    final hi = this + y;
    final x = hi - this;
    return (hi, (this - (hi - x)) + (y - x));
  }

  /// Estrin evaluation leaves independent pairs available to the CPU.
  /// An odd term first joins its neighbour, which saves a squaring.
  _Real estrin(List<_Real> terms, {_Real? square}) {
    var x = this;
    while (terms.length > 1) {
      if (terms.length.isOdd) {
        final last = terms.removeLast();
        terms.add(terms.removeLast().plusProduct(last, x));
      }
      terms = [
        for (var i = 0; i < terms.length; i += 2)
          terms[i].plusProduct(terms[i + 1], x),
      ];
      if (terms.length > 1) x = square ?? x * x;
      square = null;
    }
    return terms.single;
  }

  /// Pairs joined one after another in [square] need the fewest operations.
  _Real steps(List<_Real> terms, _Real square) => [
    for (var i = 0; i < terms.length; i += 2)
      if (i + 1 == terms.length)
        terms[i]
      else
        terms[i].plusProduct(terms[i + 1], this),
  ].reversed.reduce((sum, pair) => pair.plusProduct(sum, square));

  _Real balanced(_Table coefficients, {_Real? square}) {
    final base = owner.add(DataAddress(coefficients.symbol));
    return estrin([
      for (var i = 0; i < coefficients.values.length; i++)
        owner.real(owner.add(LoadF64(base, 8 * i))),
    ], square: square);
  }
}

int _bitsOf(double x) => (ByteData(8)..setFloat64(0, x)).getInt64(0);

/// Build an ordinary runtime body. The same scalar IR carries its result
/// in the target's floating-point return register on all three hosts.
class _Numbers(
  final Declaration name,
  final CallSignature signature, {
  final int words = 0,
}) {
  late final program = WordBuilder(name);
  late final entry = program.block(signature.doubles.length + words);
  late WordBlock block = entry;

  ValueId word(int n) => block.number(n);
  ValueId add(WordOp op) => block.add(op);
  _Real real(ValueId bits) => _Real(this, bits);
  _Real literal(double x) => real(word(_bitsOf(x)));
  _Real convert(ValueId n) => real(add(SignedI64ToF64(n)));
  _Real select(ValueId test, _Real yes, _Real no) =>
      real(add(SelectI64(test, yes.bits, no.bits)));
  _Real scale(ValueId biased) => real(add(ShiftLeftI64(biased, word(52))));
  ValueId earlier(ValueId a, ValueId b) => add(UnsignedLessI64(a, b));
  ValueId equal(ValueId a, ValueId b) => add(EqualI64(a, b));
  ValueId negative(ValueId a) => add(SignedLessI64(a, word(0)));
  ValueId both(ValueId a, ValueId b) => add(AndI64(a, b));
  ValueId either(ValueId a, ValueId b) => add(OrI64(a, b));
  ValueId not(ValueId a) => equal(a, word(0));
  ValueId fraction(ValueId x) => both(x, word(0x000fffffffffffff));
  ValueId exponent(ValueId x) => add(ShiftRightI64(x, 52));

  /// A block that only the current one reaches is as rare as that one.
  WordBlock follow([int arity = 0]) => program.block(arity)..cold = block.cold;

  /// Continue in the false successor. [answer] runs only in the true block,
  /// which is out of the way of the common result.
  void returnIf(ValueId test, _Real Function() answer) {
    final end = program.block()..cold = true, next = follow();
    block.end = Branch(test, end.edge(), next.edge());
    block = end;
    final result = answer();
    block.end = Return(result.bits);
    block = next;
  }

  LirFunction finish(_Real value) {
    block.end = Return(value.bits);
    return program.finish(signature: signature);
  }
}
