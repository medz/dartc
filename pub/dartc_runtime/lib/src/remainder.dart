part of '../dartc_runtime.dart';

/// The upper half of the unsigned bit patterns, excluding its first
/// element (-0.0), gives the negative nonzero remainders. Adding positive
/// zero to either sign of zero yields the positive zero required by num.%.
LirFunction _modulo() {
  final f = WordBuilder(NumericFunction.modulo.declaration);
  final b = f.block(2);
  final [x, y] = b.parameters;
  final r = b.add(
    CallDirect(NumericFunction.remainder.declaration, [
      x,
      y,
    ], signature: NumericFunction.remainder.signature),
  );
  final negative = b.add(UnsignedLessI64(b.number(0x8000000000000000), r));
  final magnitude = b.add(AndI64(y, b.number(0x7fffffffffffffff)));
  final correction = b.add(SelectI64(negative, magnitude, b.number(0)));
  b.end = Return(b.add(BinaryF64(.add, r, correction)));
  return f.finish(signature: NumericFunction.modulo.signature);
}

/// The remainder of truncating division, with the dividend's zero sign.
/// A finite magnitude is m * 2^(e - 1075), e = max(1, biased exponent).
/// Reducing m as an integer avoids rounding or overflowing the quotient.
LirFunction _remainder() {
  final f = WordBuilder(NumericFunction.remainder.declaration);
  final entry = f.block(2), ordered = f.block(), divide = f.block();
  final loop = f.block(2), shift = f.block(), pack = f.block();
  final invalid = f.block(), unchanged = f.block(), zero = f.block();
  final [a, b] = entry.parameters;
  final mask = entry.number(0x7fffffffffffffff);
  final x = entry.add(AndI64(a, mask)), y = entry.add(AndI64(b, mask));
  final infinity = entry.number(0x7ff0000000000000);
  final finite = entry.add(UnsignedLessI64(x, infinity));
  // Subtracting one excludes zero and admits an infinite divisor.
  final valid = entry.add(UnsignedLessI64(entry.offset(y, -1), infinity));
  entry.end = Branch(
    entry.add(AndI64(finite, valid)),
    ordered.edge(),
    invalid.edge(),
  );
  invalid.end = Return(invalid.number(0x7ff8000000000000));
  ordered.end = Branch(
    ordered.add(UnsignedLessI64(x, y)),
    unchanged.edge(),
    divide.edge(),
  );
  unchanged.end = Return(a);

  final sign = divide.add(XorI64(a, x));
  final (mx, ex) = _significand(divide, x);
  final (my, ey) = _significand(divide, y);
  divide.end = Jump(loop.edge([mx, divide.add(SubI64(ex, ey))]));

  // r * 2^d has the original residue modulo my. Each nonzero r has
  // at most 53 significant bits, so a shift removes at least 11 bits
  // of the remaining exponent difference or finishes it.
  final [m, d] = loop.parameters;
  final q = loop.add(UnsignedDivideI64(m, my));
  final r = loop.add(SubProductI64(m, q, my));
  final nonzero = f.block();
  loop.end = Branch(r, nonzero.edge(), zero.edge());
  zero.end = Return(sign);
  final space = nonzero.add(CountZerosI64(r));
  nonzero.end = Branch(d, shift.edge(), pack.edge());
  final step = _lesser(shift, d, space);
  shift.end = Jump(
    loop.edge([shift.add(ShiftLeftI64(r, step)), shift.add(SubI64(d, step))]),
  );

  // The leading one contributes the last unit of a normal exponent.
  // At exponent one, a shorter significand is already subnormal.
  final room = pack.offset(ey, -1);
  final n = _lesser(pack, pack.offset(space, -11), room);
  final high = pack.add(
    ShiftLeftI64(pack.add(SubI64(room, n)), pack.number(52)),
  );
  final low = pack.add(ShiftLeftI64(r, n));
  pack.end = Return(pack.add(OrI64(sign, pack.add(AddI64(high, low)))));
  return f.finish(signature: NumericFunction.remainder.signature);
}

(ValueId, ValueId) _significand(WordBlock b, ValueId bits) {
  final e = b.add(ShiftRightI64(bits, 52));
  final leading = b.add(SelectI64(e, b.number(1 << 52), b.number(0)));
  final fraction = b.add(AndI64(bits, b.number((1 << 52) - 1)));
  return (b.add(OrI64(leading, fraction)), b.add(SelectI64(e, e, b.number(1))));
}

ValueId _lesser(WordBlock b, ValueId a, ValueId c) =>
    b.add(SelectI64(b.add(UnsignedLessI64(a, c)), a, c));
