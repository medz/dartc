@TestOn('mac-os')
@Tags(['native'])
@Timeout.factor(6)
library;

import 'dart:math';

import 'package:test/test.dart';

import '../support/programs.dart';

const _fraction = 0xfffffffffffff;

/// Orders [integer] and the binary64 encoded by [bits] as exact rationals.
/// Two means unordered.
int _order(int integer, int bits) {
  final exponent = (bits >>> 52) & 2047, fraction = bits & _fraction;
  if (exponent == 2047) {
    if (fraction != 0) return 2;
    return bits < 0 ? 1 : -1;
  }
  var numerator = BigInt.from(fraction);
  if (exponent != 0) numerator += BigInt.one << 52;
  if (bits < 0) numerator = -numerator;
  final power = max(1, exponent) - 1023 - 52;
  final value = BigInt.from(integer);
  final comparison = power < 0
      ? (value << -power).compareTo(numerator)
      : value.compareTo(numerator << power);
  return comparison.sign;
}

void main() {
  test('mixed comparisons order exact integers and binary64 values', () async {
    final random = Random(58);
    final pairs = <(int, int)>[];
    for (var power = 0; power <= 63; power++) {
      final magnitude = BigInt.one << power;
      for (final sign in [-1, 1]) {
        final near =
            magnitude * BigInt.from(sign) + BigInt.from(random.nextInt(5) - 2);
        final integer = near.toSigned(64).toInt();
        final bits = (sign < 0 ? 1 << 63 : 0) | ((power + 1023) << 52);
        pairs.add((integer, bits + random.nextInt(3) - 1));
      }
    }
    for (final sign in [0, 1 << 63]) {
      for (final bits in [
        0,
        1,
        _fraction,
        1 << 52,
        0x7fefffffffffffff,
        0x7ff0000000000000,
        0x7ff8000000000001,
      ]) {
        pairs.add((random.nextInt(3) - 1, bits | sign));
      }
    }
    pairs.add((9007199254740993, 0x4340000000000000));
    final source =
        """
import 'dart:typed_data';

int order(num a, num b) => a < b ? -1 : a == b ? 0 : a > b ? 1 : 2;
void main() {
  final word = ByteData(8);
  for (final (i, bits, expected) in const [
${[for (final (i, bits) in pairs) '    ($i, $bits, ${_order(i, bits)}),'].join('\n')}
  ]) {
    word.setInt64(0, bits);
    final d = word.getFloat64(0);
    if (order(i, d) != expected ||
        order(d, i) != (expected == 2 ? 2 : -expected)) {
      print([i, bits, expected]);
      return;
    }
  }
  print('ok');
}
""";
    await checkGenerated(source, ['ok']);
  });
}
