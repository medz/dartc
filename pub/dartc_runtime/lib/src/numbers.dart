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

  // Round to 26 significant bits. Both halves have at most 27 bits,
  // and the product of the high halves is exactly representable.
  _Real get _high => owner.real(
    owner.add(
      AndI64(owner.block.offset(bits, 1 << 26), owner.word(-(1 << 27))),
    ),
  );

  /// Error of a product of reduced arguments, with normal partial products.
  _Real productError(_Real y, _Real product) {
    final a = _high, u = this - a;
    if (bits == y.bits) {
      final cross = u * a;
      return ((a * a - product) + cross + cross) + u * u;
    }
    final b = y._high, v = y - b;
    return ((a * b - product) + u * b + v * a) + u * v;
  }

  /// An exact two-term sum when |this| >= |y| or the first term is zero.
  (_Real, _Real) leadingSum(_Real y) {
    final h = this + y;
    return (h, y - (h - this));
  }

  (_Real, _Real) sum(_Real y) {
    final hi = this + y;
    final x = hi - this;
    return (hi, (this - (hi - x)) + (y - x));
  }

  /// The argument lies within 2^51 of zero. The addition rounds to
  /// integer units and the biased encoding gives the same integer.
  (_Real, ValueId) rounded() {
    final bias = owner.literal(6755399441055744.0);
    final value = this + bias;
    return (value - bias, owner.add(SubI64(value.bits, bias.bits)));
  }

  /// Estrin evaluation leaves independent pairs available to the CPU.
  _Real balanced(_Table coefficients) {
    final base = owner.add(DataAddress(coefficients.symbol));
    _Real element(int i) => owner.real(owner.add(LoadF64(base, 8 * i)));
    var n = coefficients.values.length;
    var x = this;
    List<_Real> pairs(_Real Function(int) read) => [
      for (var i = 0; i + 1 < n; i += 2) read(i) + x * read(i + 1),
      if (n.isOdd) read(n - 1),
    ];
    var terms = pairs(element);
    while (terms.length > 1) {
      n = terms.length;
      x = x * x;
      terms = pairs(terms.elementAt);
    }
    return terms.single;
  }

  _Real polynomial(List<double> coefficients) {
    var p = owner.literal(coefficients.last);
    for (var i = coefficients.length - 2; i >= 0; i--) {
      p = owner.literal(coefficients[i]) + this * p;
    }
    return p;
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

  /// Continue in the false successor. [answer] runs only in the true block.
  void returnIf(ValueId test, _Real Function() answer) {
    final end = program.block(), next = program.block();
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
