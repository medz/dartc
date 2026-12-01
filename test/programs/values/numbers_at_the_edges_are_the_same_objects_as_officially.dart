import 'dart:typed_data';

bool sameBoxed(Object a, Object b) => identical(a, b);

int checkIdentity() {
  final word = ByteData(8);
  double fromBits(int bits) => (word..setInt64(0, bits)).getFloat64(0);
  var count = 0;
  for (final sign in [0, 1 << 63]) {
    for (final exponent in [0, 1, 1023, 1075, 1085, 1086, 2046, 2047]) {
      for (final fraction in [0, 1, 1 << 51, (1 << 52) - 1]) {
        final bits = sign | (exponent << 52) | fraction;
        final a = fromBits(bits);
        for (final other in [bits, bits ^ 1, bits ^ (1 << 63)]) {
          final b = fromBits(other), same = bits == other;
          if (identical(a, b) != same || sameBoxed(a, b) != same) {
            throw StateError('identity at $bits and $other');
          }
          count++;
        }
        if (a >= -9223372036854775808.0 && a < 9223372036854775808.0) {
          final i = a.toInt();
          if (sameBoxed(a, i) || (a == i && a.hashCode != i.hashCode)) {
            throw StateError('identity or hash at $bits and $i');
          }
        }
      }
    }
  }
  return count;
}

void main() {
  for (final d in [
    0.0,
    -0.0,
    1.0,
    1e18,
    9.2e18,
    -9.2e18,
    -9223372036854775808.0,
    1.5,
    double.nan,
    double.infinity,
  ]) {
    print('$d ${d.hashCode}');
  }
  // expect: 0.0 0
  // expect: -0.0 0
  // expect: 1.0 11601
  // expect: 1000000000000000000.0 781410608
  // expect: 9200000000000000000.0 405328623
  // expect: -9200000000000000000.0 405220670
  // expect: -9223372036854776000.0 5800
  // expect: 1.5 4609434219686920192
  // expect: NaN 4609434220760662016
  // expect: Infinity 4607182420946452480
  for (final i in [0, 1, -1, 1 << 62, -(1 << 63), 9223372036854775807]) {
    print('$i ${i.hashCode}');
  }
  // expect: 0 0
  // expect: 1 11601
  // expect: -1 0
  // expect: 4611686018427387904 2900
  // expect: -9223372036854775808 5800
  // expect: 9223372036854775807 15352
  print(checkIdentity()); // expect: 192
}
