import 'dart:math';
import 'dart:typed_data';

Never mismatch(String op, int seed, int lane) =>
    throw StateError('$op at seed $seed, lane $lane');

bool same(double actual, double expected) => actual.isNaN
    ? expected.isNaN
    : actual == expected &&
          (actual != 0 || actual.isNegative == expected.isNegative);

void main() {
  final random = Random(135), rounded = Float32List(1);
  final edges = [
    0,
    -0x80000000,
    1,
    -1,
    0x7fffffff,
    0x7f800000,
    0xff800000,
    0x7fc01234,
    0x3f800000,
    0xbf800000,
    0x7f7fffff,
  ];
  int word(int index) =>
      (index < edges.length ? edges[index] : random.nextInt(1 << 32)).toSigned(
        32,
      );
  for (var seed = 0; seed < 24; seed++) {
    final m = List.generate(4, (k) => word(seed + k));
    final n = List.generate(4, (k) => word((seed * 3 + 3 - k) % 32));
    final i = Int32x4(m[0], m[1], m[2], m[3]);
    final j = Int32x4(n[0], n[1], n[2], n[3]);
    final a = Float32x4.fromInt32x4Bits(i), b = Float32x4.fromInt32x4Bits(j);
    final xs = [a.x, a.y, a.z, a.w], ys = [b.x, b.y, b.z, b.w];
    void integer(String op, Int32x4 result, int Function(int k) expected) {
      final lanes = [result.x, result.y, result.z, result.w];
      for (var k = 0; k < 4; k++) {
        if (lanes[k] != expected(k).toSigned(32)) mismatch(op, seed, k);
      }
    }

    void single(String op, Float32x4 result, double Function(int k) expected) {
      final lanes = [result.x, result.y, result.z, result.w];
      for (var k = 0; k < 4; k++) {
        rounded[0] = expected(k);
        if (!same(lanes[k], rounded[0])) mismatch(op, seed, k);
      }
    }

    final u = Float64x2(xs[0], xs[1]), v = Float64x2(ys[0], ys[1]);
    void wide(String op, Float64x2 result, double Function(int k) expected) {
      if (!same(result.x, expected(0))) mismatch(op, seed, 0);
      if (!same(result.y, expected(1))) mismatch(op, seed, 1);
    }

    integer('i+', i + j, (k) => m[k] + n[k]);
    integer('i-', i - j, (k) => m[k] - n[k]);
    integer('&', i & j, (k) => m[k] & n[k]);
    integer('|', i | j, (k) => m[k] | n[k]);
    integer('^', i ^ j, (k) => m[k] ^ n[k]);
    integer('<<', i << n[0], (k) => m[k] << (n[0] & 31));
    integer('>>', i >> n[0], (k) => m[k] >> (n[0] & 31));
    integer('>>>', i >>> n[0], (k) => m[k].toUnsigned(32) >> (n[0] & 31));
    integer('iabs', i.abs(), (k) => m[k].abs());
    integer('imin', i.min(j), (k) => min(m[k], n[k]));
    integer('imax', i.max(j), (k) => max(m[k], n[k]));
    integer('i=', i.equal(j), (k) => m[k] == n[k] ? -1 : 0);
    integer('i>', i.greaterThan(j), (k) => m[k] > n[k] ? -1 : 0);
    integer('f=', a.equal(b), (k) => xs[k] == ys[k] ? -1 : 0);
    integer('f!=', a.notEqual(b), (k) => xs[k] != ys[k] ? -1 : 0);
    integer('f<', a.lessThan(b), (k) => xs[k] < ys[k] ? -1 : 0);
    integer('f<=', a.lessThanOrEqual(b), (k) => xs[k] <= ys[k] ? -1 : 0);
    single('f+', a + b, (k) => xs[k] + ys[k]);
    single('f-', a - b, (k) => xs[k] - ys[k]);
    single('f*', a * b, (k) => xs[k] * ys[k]);
    single('f/', a / b, (k) => xs[k] / ys[k]);
    single('fsqrt', a.sqrt(), (k) => sqrt(xs[k]));
    single('fabs', a.abs(), (k) => xs[k].abs());
    wide('dabs', u.abs(), (k) => xs[k].abs());
    if (List.generate(
      4,
      (k) => xs[k].isFinite && ys[k].isFinite && xs[k] != ys[k],
    ).every((pair) => pair)) {
      single('fmin', a.min(b), (k) => min(xs[k], ys[k]));
      single('fmax', a.max(b), (k) => max(xs[k], ys[k]));
      wide('dmin', u.min(v), (k) => min(xs[k], ys[k]));
      wide('dmax', u.max(v), (k) => max(xs[k], ys[k]));
    }
    wide('d+', u + v, (k) => xs[k] + ys[k]);
    wide('d-', u - v, (k) => xs[k] - ys[k]);
    wide('d*', u * v, (k) => xs[k] * ys[k]);
    wide('d/', u / v, (k) => xs[k] / ys[k]);
    wide('dsqrt', u.sqrt(), (k) => sqrt(xs[k]));
  }
  print('all lanes agree'); // expect: all lanes agree
}
