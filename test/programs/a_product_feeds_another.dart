import 'dart:typed_data';

/// Two products of polynomials modulo x^128 + x^7 + x^2 + x + 1, as GHASH
/// orders their bits, where the second takes what the first gives. A processor
/// with an instruction for them is asked for it where [main] starts, which
/// still has its arguments.
void main(List<String> arguments) {
  final words = Int64List(4);
  var seed = arguments.length + 7;
  int next() => seed = seed * 6364136223846793005 + 1442695040888963407;
  for (var i = 0; i < 50; i++) {
    for (var j = 0; j < 4; j++) {
      words[j] = next();
    }
    final high = next(), low = next();
    final once = _times(_joined(words[0], words[1]), _joined(high, low));
    final twice = _times(once, _joined(words[2], words[3]));
    _multiplyTwice(words, high, low);
    assert(_joined(words[0], words[1]) == twice);
  }
  assert(arguments.isEmpty);
}

void _multiplyTwice(Int64List to, int high, int low) {
  final a = to[0], b = to[1];
  var x = 0, y = 0;
  for (var i = 0; i < 128; i++) {
    if ((i < 64 ? a : b) >>> 63 - (i & 63) & 1 == 1) {
      x ^= high;
      y ^= low;
    }
    final last = low & 1;
    low = low >>> 1 | high << 63;
    high >>>= 1;
    if (last == 1) high ^= 0xe1 << 56;
  }
  high = to[2];
  low = to[3];
  var p = 0, q = 0;
  for (var i = 0; i < 128; i++) {
    if ((i < 64 ? x : y) >>> 63 - (i & 63) & 1 == 1) {
      p ^= high;
      q ^= low;
    }
    final last = low & 1;
    low = low >>> 1 | high << 63;
    high >>>= 1;
    if (last == 1) high ^= 0xe1 << 56;
  }
  to[0] = p;
  to[1] = q;
}

BigInt _joined(int high, int low) =>
    BigInt.from(high).toUnsigned(64) << 64 | BigInt.from(low).toUnsigned(64);

BigInt _times(BigInt a, BigInt b) {
  var sum = BigInt.zero;
  for (var i = 127; i >= 0; i--) {
    if ((a >> i).isOdd) sum ^= b;
    b = b.isOdd ? b >> 1 ^ BigInt.from(0xe1) << 120 : b >> 1;
  }
  return sum;
}
