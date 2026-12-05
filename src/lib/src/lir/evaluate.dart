import 'instruction.dart';

/// A broken LIR precondition: always a compiler bug, never a Dart exception.
final class LirFault(final String message) implements Exception {
  @override
  String toString() => 'LirFault: $message';
}

/// How many low bits of [word], which is not 0, are zero.
int trailingZeros(int word) {
  if (word == 0) throw LirFault('Trailing zeros of 0.');
  final lowest = word & -word;
  return lowest < 0 ? 63 : lowest.bitLength - 1;
}

int evaluateInt(IntOp op, int left, int right) {
  if ((op == .div || op == .rem) && right == 0) {
    throw LirFault('Division by zero.');
  }
  if ((op == .shl || op == .sar || op == .shr) && (right < 0 || right > 63)) {
    throw LirFault('Shift by $right.');
  }
  return switch (op) {
    .add => left + right,
    .sub => left - right,
    .mul => left * right,
    .div => left ~/ right,
    .rem => left.remainder(right),
    .and => left & right,
    .or => left | right,
    .xor => left ^ right,
    .shl => left << right,
    .sar => left >> right,
    .shr => left >>> right,
  };
}

double evaluateFloat(FloatOp op, double left, double right) => switch (op) {
  .add => left + right,
  .sub => left - right,
  .mul => left * right,
  .div => left / right,
};

bool compareValues(Relation relation, Object? left, Object? right) {
  if (left is! num || right is! num) {
    final same = left == right;
    return relation == .eq ? same : !same;
  }
  const sign = 1 << 63;
  if (relation.isUnsigned) {
    left = (left as int) ^ sign;
    right = (right as int) ^ sign;
  }
  return switch (relation) {
    .eq => left == right,
    .ne => left != right,
    .lt || .ult => left < right,
    .le || .ule => left <= right,
    .gt || .ugt => left > right,
    .ge || .uge => left >= right,
  };
}
