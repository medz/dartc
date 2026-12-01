import 'dart:typed_data';

/// One operation on the 128 bits of SIMD values.
enum SimdOp() {
  addF32,
  subF32,
  mulF32,
  divF32,
  sqrtF32,
  addF64,
  subF64,
  mulF64,
  divF64,
  sqrtF64,
  addI32,
  subI32,
  andI32,
  orI32,
  xorI32,
  eqF32,
  ltF32,
  leF32,
  neF32,
  eqI32,
  gtI32,
  shlI32,
  sarI32,
  shrI32,
  minF32,
  maxF32,
  minF64,
  maxF64;

  bool get shift => this == shlI32 || this == sarI32 || this == shrI32;
  bool get minMax =>
      this == minF32 || this == maxF32 || this == minF64 || this == maxF64;
  bool get unary => this == sqrtF32 || this == sqrtF64;

  /// The two result words, interpreted using Dart's lane operations.
  (int, int) apply((int, int) left, (int, int) right) {
    ByteBuffer bits((int, int) words) =>
        Int64List.fromList([words.$1, words.$2]).buffer;
    final l = bits(left), r = bits(right);
    final buffer = Int64List(2).buffer;
    final floats = buffer.asFloat32x4List(), doubles = buffer.asFloat64x2List();
    final integers = buffer.asInt32x4List();
    final a = l.asFloat32x4List()[0], b = r.asFloat32x4List()[0];
    final x = l.asFloat64x2List()[0], y = r.asFloat64x2List()[0];
    final i = l.asInt32x4List()[0], j = r.asInt32x4List()[0];
    switch (this) {
      case addF32:
        floats[0] = a + b;
      case subF32:
        floats[0] = a - b;
      case mulF32:
        floats[0] = a * b;
      case divF32:
        floats[0] = a / b;
      case sqrtF32:
        floats[0] = a.sqrt();
      case addF64:
        doubles[0] = x + y;
      case subF64:
        doubles[0] = x - y;
      case mulF64:
        doubles[0] = x * y;
      case divF64:
        doubles[0] = x / y;
      case sqrtF64:
        doubles[0] = x.sqrt();
      case addI32:
        integers[0] = i + j;
      case subI32:
        integers[0] = i - j;
      case andI32:
        integers[0] = i & j;
      case orI32:
        integers[0] = i | j;
      case xorI32:
        integers[0] = i ^ j;
      case eqF32:
        integers[0] = a.equal(b);
      case neF32:
        integers[0] = a.notEqual(b);
      case ltF32:
        integers[0] = a.lessThan(b);
      case leF32:
        integers[0] = a.lessThanOrEqual(b);
      case eqI32:
        integers[0] = i.equal(j);
      case shlI32:
        integers[0] = i << j.x;
      case sarI32:
        integers[0] = i >> j.x;
      case shrI32:
        integers[0] = i >>> j.x;
      case minF32:
        floats[0] = a.lessThan(b).select(a, b);
      case maxF32:
        floats[0] = a.greaterThan(b).select(a, b);
      case minF64:
        doubles[0] = Float64x2(x.x < y.x ? x.x : y.x, x.y < y.y ? x.y : y.y);
      case maxF64:
        doubles[0] = Float64x2(x.x > y.x ? x.x : y.x, x.y > y.y ? x.y : y.y);
      case gtI32:
        integers[0] = i.greaterThan(j);
    }
    final words = buffer.asInt64List();
    return (words[0], words[1]);
  }
}
