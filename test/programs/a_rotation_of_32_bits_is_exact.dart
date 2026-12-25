// Shifts that turn the low half of a word, and shifts that only look so: an int
// has 64 bits, and those of the high half move down.
import 'dart:typed_data';

const _low = 0xffffffff;

int _right(int x, int n) => x >>> n | x << 32 - n & _low;

int _left(int x, int n) => (x << n | x >> 32 - n) & _low;

@pragma('vm:never-inline')
int _whole(int x) => _right(x, 7) ^ _left(x, 3);

@pragma('vm:never-inline')
int _half(int x) => _right(x & _low, 31) - _left(x & _low, 31);

@pragma('vm:never-inline')
int _signed(int x) => _right(x.toSigned(32), 5);

@pragma('vm:never-inline')
int _unmasked(int x) => (x & _low) >>> 9 | (x & _low) << 23;

@pragma('vm:never-inline')
int _others(int x, int y) =>
    (x & _low) >>> 9 | (y & _low) << 23 & _low ^ _right(y & 0x1ffffffff, 1);

@pragma('vm:never-inline')
int _elements(Uint32List words, Int32List signed, int x) {
  words[0] = x;
  signed[0] = x;
  return _right(words[0], 13) * 3 + _right(signed[0], 13);
}

@pragma('vm:never-inline')
int _looped(int x, int y) {
  var a = x & _low, b = y & _low, c = y;
  for (var i = 0; i < 4; i++) {
    final sum = a + _right(b, 6) & _low;
    c += _right(c, 2);
    b = a ^ _left(a, 11);
    a = sum;
  }
  return a ^ b ^ c;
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
  final words = Uint32List(1), signed = Int32List(1);
  print(_right(0x12345678, 8).toRadixString(16));
  for (final x in numbers) {
    var hash = 0;
    for (final y in numbers) {
      for (final result in [
        _whole(x),
        _half(x),
        _signed(x),
        _unmasked(x),
        _others(x, y),
        _elements(words, signed, x),
        _looped(x, y),
      ]) {
        hash = hash * 31 + result;
      }
    }
    print(hash);
  }
}
