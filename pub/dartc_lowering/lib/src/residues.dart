part of '../dartc_lowering.dart';

/// Enclose the integer expression in [-limit,limit] or [0,limit].
/// Follow only definitions with a nonnegative literal operand. Each
/// step visits a strict dominator. Check the intermediate operations
/// too, since a wrapped product need not have its inputs' signs.
extension on _LoopBounds {
  ({int limit, bool nonnegative})? exactRange(ValueId value, BlockId where) {
    const exact = 1 << 53;
    final chain = <(BinaryWord, int)>[];
    var upper = bound(value, where);
    while (upper == null) {
      final op = _defs[value]?.$2;
      if (op is! BinaryWord) return null;
      final c = literal(op.right);
      if (c == null) return null;
      if (op is IntAnd || op is IntModulo) {
        upper = op is IntAnd ? c : c - 1;
        break;
      }
      if (op is! IntAdd && op is! IntSubtract && op is! IntMultiply) {
        return null;
      }
      chain.add((op, c));
      value = op.left;
      upper = bound(value, where);
    }
    if (upper > exact) return null;
    var limit = upper;
    var nonnegative = true;
    for (final (op, c) in chain.reversed) {
      if (op is IntMultiply) {
        if (c != 0 && limit > exact ~/ c) return null;
        limit *= c;
      } else {
        if (c > exact - limit) return null;
        limit += c;
        if (op is IntSubtract) nonnegative = false;
      }
    }
    return (limit: limit, nonnegative: nonnegative);
  }
}

/// Write a finite nonzero binary64 divisor as d / 2^s. Both the
/// numerator and every unsigned residue fit in 53 bits. Larger scales
/// and subnormal divisors remain on the general floating-point path.
(int, int)? _dyadic(int bits) {
  final exponent = (bits >>> 52) & 2047;
  if (exponent == 0 || exponent > 1075) return null;
  final m = (1 << 52) | (bits & ((1 << 52) - 1));
  final shift = 1075 - exponent;
  final zeros = (m & -m).bitLength - 1;
  final drop = zeros < shift ? zeros : shift;
  return (m >>> drop, shift - drop);
}

extension on _Lowering {
  WordOp _numericCall(NumericCall call) {
    final fn = call.function;
    if (fn == .remainder || fn == .modulo) {
      final [x, y] = call.arguments;
      if ((_sources[x], _sources[y]) case (
        IntToDouble(:final value),
        IntLiteral(value: final divisor),
      )) {
        final reduced = _scaledResidue(value, divisor, fn == .modulo);
        if (reduced != null) return reduced;
      }
    }
    return CallDirect(fn.declaration, call.arguments, signature: fn.signature);
  }

  // x / (d/2^s) and (x*2^s) / d have the same truncating quotient.
  // Work with nonnegative magnitudes, then restore the sign, even for
  // a zero remainder. Modulo instead returns a nonnegative residue.
  WordOp? _scaledResidue(ValueId x, int bits, bool modulo) {
    final scale = _dyadic(bits);
    if (scale == null) return null;
    final (d, shift) = scale;
    if (shift >= 63) return null;
    final range = _bounds.exactRange(x, _sourceBlock);
    if (range == null || range.limit > 0x7fffffffffffffff >>> shift) {
      return null;
    }
    final limit = range.limit << shift;
    final zero = _number(0);
    final negative = range.nonnegative ? null : _add(SignedLessI64(x, zero));
    final magnitude = negative == null
        ? x
        : _add(SelectI64(negative, _add(SubI64(zero, x)), x));
    final scaled = shift == 0
        ? magnitude
        : _add(ShiftLeftI64(magnitude, _number(shift)));
    final divisor = _number(d);
    final quotient = _quotient(scaled, divisor, limit, d);
    var residue = _add(SubProductI64(scaled, quotient, divisor));
    if (modulo && negative != null) {
      final complement = _add(SubI64(divisor, residue));
      final nonzero = _add(SelectI64(residue, complement, zero));
      residue = _add(SelectI64(negative, nonzero, residue));
    }
    WordOp result = SignedI64ToF64(residue);
    if (shift != 0) {
      result = BinaryF64(
        .multiply,
        _add(result),
        _number((1023 - shift) << 52),
      );
    }
    if (!modulo && negative != null) {
      return OrI64(_add(result), _add(AndI64(x, _number(1 << 63))));
    }
    return result;
  }
}
