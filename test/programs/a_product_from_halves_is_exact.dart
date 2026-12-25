// Both words of a product of 128 bits from the halves of its factors, and sums
// that only look so. BigInt tells what the right ones are.
const _low = 0xffffffff;

@pragma('vm:never-inline')
int _twoSteps(int a, int b) {
  final x = a & _low, y = a >>> 32, u = b & _low, v = b >>> 32;
  final middle = y * u + (x * u >>> 32);
  final other = x * v + (middle & _low);
  return y * v + (middle >>> 32) + (other >>> 32);
}

@pragma('vm:never-inline')
int _columns(int a, int b) {
  final x = _low & a, y = a >> 32 & _low, u = _low & b, v = b >> 32 & _low;
  final ll = u * x, lh = x * v, hl = u * y;
  final middle = (ll >>> 32) + (lh & _low) + (hl & _low);
  return (middle >>> 32) + (lh >>> 32) + (hl >>> 32) + v * y;
}

@pragma('vm:never-inline')
int _signed(int a, int b) {
  final x = a & _low, y = a >> 32, u = b & _low, v = b >> 32;
  final middle = y * u + (x * u >>> 32);
  final other = x * v + (middle & _low);
  return (other >> 32) + (y * v + (middle >> 32));
}

@pragma('vm:never-inline')
int _square(int a) => _twoSteps(a, a);

@pragma('vm:never-inline')
(int, int) _both(int a, int b) {
  final x = a & _low, y = a >>> 32, u = b & _low, v = b >>> 32;
  final ll = x * u;
  final middle = y * u + (ll >>> 32);
  final other = x * v + (middle & _low);
  return (y * v + (middle >>> 32) + (other >>> 32), other << 32 | ll & _low);
}

/// The sum of the middle products loses its carry.
@pragma('vm:never-inline')
int _lossy(int a, int b) {
  final x = a & _low, y = a >>> 32, u = b & _low, v = b >>> 32;
  return y * v + (y * u + x * v + (x * u >>> 32) >>> 32);
}

/// Has the highest product where a middle one belongs.
@pragma('vm:never-inline')
int _mixed(int a, int b) {
  final x = a & _low, y = a >>> 32, u = b & _low, v = b >>> 32;
  final middle = y * v + (x * u >>> 32);
  final other = x * v + (middle & _low);
  return y * v + (middle >>> 32) + (other >>> 32);
}

void main() {
  const words = [
    0,
    1,
    -1,
    3,
    _low,
    _low + 1,
    _low + 2,
    0x7fffffff,
    0x80000000,
    -0x80000000,
    0x7fffffffffffffff,
    -0x8000000000000000,
    -0x7fffffffffffffff,
    0x123456789abcdef0,
    -0x61c8864680b583eb,
  ];
  BigInt unsigned(int n) => BigInt.from(n).toUnsigned(64);
  var wrong = 0, lossy = 0, mixed = 0;
  void check(int high, BigInt product) {
    if (unsigned(high) != (product >> 64).toUnsigned(64)) wrong++;
  }

  for (final a in words) {
    check(_square(a), unsigned(a) * unsigned(a));
    for (final b in words) {
      final product = unsigned(a) * unsigned(b);
      check(_twoSteps(a, b), product);
      check(_columns(a, b), product);
      check(_signed(a, b), BigInt.from(a) * BigInt.from(b));
      final (high, low) = _both(a, b);
      check(high, product);
      if (low != a * b) wrong++;
      lossy = lossy * 31 + _lossy(a, b) & 0xffffffffffff;
      mixed = mixed * 31 + _mixed(a, b) & 0xffffffffffff;
    }
  }
  print('$wrong wrong, $lossy, $mixed');
}
