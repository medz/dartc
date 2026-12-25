// What sums and differences of words carry into the next one, and terms that
// only look so. BigInt tells what the right words are.
const _lowest = -0x8000000000000000;

/// The sum of two numbers of the same length, the lowest word first, and what
/// it carries at the end.
(List<int>, int) _sum(List<int> a, List<int> b) {
  final sum = <int>[];
  var carry = 0;
  for (var i = 0; i < a.length; i++) {
    final x = a[i], y = b[i], s = x + y + carry;
    carry = ((x & y) | ((x | y) & ~s)) >>> 63;
    sum.add(s);
  }
  return (sum, carry);
}

(List<int>, int) _difference(List<int> a, List<int> b) {
  final difference = <int>[];
  var borrow = 0;
  for (var i = 0; i < a.length; i++) {
    final x = a[i], y = b[i], d = x - y - borrow;
    borrow = ((~x & y) | (~(x ^ y) & d)) >>> 63;
    difference.add(d);
  }
  return (difference, borrow);
}

bool _isBelow(int a, int b) => a ^ _lowest < b ^ _lowest;

/// The same sum by comparisons.
(List<int>, int) _compared(List<int> a, List<int> b) {
  final sum = <int>[];
  var carry = 0;
  for (var i = 0; i < a.length; i++) {
    final part = a[i] + b[i], s = part + carry;
    carry = _isBelow(part, a[i]) ? 1 : 0;
    if (_isBelow(s, part)) carry++;
    sum.add(s);
  }
  return (sum, carry);
}

/// The third word can be more than one, so its carry is another.
int _third(int a, int b, int c) {
  final s = a + b + c;
  return ((a & b) | ((a | b) & ~s)) >>> 63;
}

/// Turns another bit, so the signs stay.
bool _turnedByOne(int a, int b) => a ^ 1 < b ^ 1;

BigInt _number(List<int> words, [int above = 0]) {
  var n = BigInt.from(above);
  for (final word in words.reversed) {
    n = n << 64 | BigInt.from(word).toUnsigned(64);
  }
  return n;
}

void main() {
  const words = [0, 1, 2, -1, -2, 0x7fffffffffffffff, _lowest, 0x123456789];
  var wrong = 0, carries = 0, borrows = 0;
  for (final a in words) {
    for (final b in words) {
      for (final c in words) {
        final x = [a, b, c], y = [c, a, b];
        final total = _number(x) + _number(y);
        for (final (sum, carry) in [_sum(x, y), _compared(x, y)]) {
          if (_number(sum, carry) != total) wrong++;
          carries += carry;
        }
        final (difference, borrow) = _difference(x, y);
        final rest = _number(x) - _number(y);
        if (_number(difference, -borrow) != rest) wrong++;
        borrows += borrow;
      }
    }
  }
  print('$wrong wrong, $carries carries, $borrows borrows');
  print([for (final c in words) _third(-1, -1, c)]);
  print([for (final a in words) _turnedByOne(a, 1)]);
}
