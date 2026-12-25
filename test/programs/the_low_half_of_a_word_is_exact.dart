// Masks of 32 bits around arithmetic, of which something may also read the
// whole word.
import 'dart:typed_data';

const _low = 0xffffffff;

@pragma('vm:never-inline')
int _sum(int a, int b, int c) => ((a + b & _low) + c & _low) - a;

@pragma('vm:never-inline')
int _both(int a, int b) {
  final sum = a + b;
  return (sum & _low) ^ sum >> 3;
}

@pragma('vm:never-inline')
int _twice(int a, int b) => (a * b & _low) & _low;

@pragma('vm:never-inline')
int _difference(int a, int b) => (a - b & _low) ~/ 3 + (7 - a & _low);

@pragma('vm:never-inline')
int _inverted(int a, int b) => (~a & _low & b | a << 7 & _low) >>> 1;

@pragma('vm:never-inline')
int _halved(int a) => (a & _low) >>> 5 | (a & _low) << 27;

@pragma('vm:never-inline')
int _stored(Uint32List words, int a, int b) {
  words[0] = (a + b & _low) * b;
  words[1] = a - b;
  return words[0] - words[1];
}

@pragma('vm:never-inline')
int _chosen(int a, int b) => (a + b & _low) == 0 ? a & _low : a - b & _low;

@pragma('vm:never-inline')
int _looped(int a, int b) {
  var x = a, y = b;
  for (var i = 0; i < 5; i++) {
    x = x + y & _low;
    y = y * 31 + x;
  }
  return x ^ y;
}

void main() {
  const numbers = [
    0,
    1,
    -1,
    0x7fffffff,
    0x80000000,
    0xffffffff,
    0x100000000,
    -0x80000000,
    0x123456789abcdef0,
    0x7fffffffffffffff,
  ];
  final words = Uint32List(2);
  for (final a in numbers) {
    var hash = 0;
    for (final b in numbers) {
      for (final result in [
        _sum(a, b, b >> 1),
        _both(a, b),
        _twice(a, b),
        _difference(a, b),
        _inverted(a, b),
        _halved(a),
        _stored(words, a, b),
        _chosen(a, b),
        _looped(a, b),
      ]) {
        hash = hash * 31 + result;
      }
    }
    print(hash);
  }
}
