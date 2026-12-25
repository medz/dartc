// Shifts, products and numbers of 32 bits in lanes give what single elements do.
import 'dart:math';
import 'dart:typed_data';

void shifted(List<int> to, Uint32List a, Int32List b) {
  for (var i = 0; i < to.length; i++) {
    to[i] = (a[i] >> 3) ^ (b[i] >> 5) ^ (b[i] >>> 7) ^ (a[i] << 9);
  }
}

void shiftedHalves(Int16List to, Uint16List a) {
  for (var i = 0; i < to.length; i++) {
    to[i] = (to[i] >> 2) + (a[i] >> 11) - (a[i] << 3);
  }
}

void shiftedBytes(Uint8List to, Int8List a) {
  for (var i = 0; i < to.length; i++) {
    to[i] = (to[i] >> 3) + (a[i] << 2) ^ (a[i] >> 1);
  }
}

/// The bits above an element are not those that a shift brings down.
void overflowing(Uint32List to, Uint32List a) {
  for (var i = 0; i < to.length; i++) {
    to[i] = (a[i] + a[i] >> 1) + (a[i] * 3 >> 4);
  }
}

/// A mask with a gap takes a number below the least one before.
void gaps(Uint8List a, Uint16List b, Uint32List c, Uint8List d) {
  for (var i = 0; i < a.length; i++) {
    a[i] = ((a[i] + 0x200 & 0x5ff) - 0x200) >> 2;
  }
  for (var i = 0; i < b.length; i++) {
    b[i] = ((b[i] + 0x20000 & 0x5ffff) - 0x20000) >> 2;
  }
  for (var i = 0; i < c.length; i++) {
    c[i] = ((c[i] + 0x200000000 & 0x5ffffffff) - 0x200000000) >> 2;
  }
  for (var i = 0; i < d.length; i++) {
    d[i] = (d[i] + 0x200 & 0x5ff) - 0x200 > 5 ? 1 : 2;
  }
}

void turned(Uint32List to, int by) {
  for (var i = 0; i < to.length; i++) {
    final mixed = to[i] * 0x9e3779b1 + by & 0xffffffff;
    to[i] = (mixed << 13 | mixed >>> 19) & 0xffffffff;
  }
}

void halves(Int16List to, Int16List a) {
  for (var i = 0; i < to.length; i++) {
    to[i] = to[i] * a[i] + 3 * a[i];
  }
}

/// More products than there are registers for lanes.
void spilled(Int32List to, Int32List a, List<int> m) {
  final [m0, m1, m2, m3, m4, m5, ...] = m;
  for (var i = 0; i < to.length; i++) {
    final x = a[i], y = to[i];
    final p0 = (x ^ m0) * (y + 0);
    final p1 = (x ^ m1) * (y + 1);
    final p2 = (x ^ m2) * (y + 2);
    final p3 = (x ^ m3) * (y + 3);
    final p4 = (x ^ m4) * (y + 4);
    final p5 = (x ^ m5) * (y + 5);
    final p6 = (x ^ m0) * (y + 6);
    final p7 = (x ^ m1) * (y + 7);
    final p8 = (x ^ m2) * (y + 8);
    final p9 = (x ^ m3) * (y + 9);
    final p10 = (x ^ m4) * (y + 10);
    final p11 = (x ^ m5) * (y + 11);
    final p12 = (x ^ m0) * (y + 12);
    final p13 = (x ^ m1) * (y + 13);
    final p14 = (x ^ m2) * (y + 14);
    final p15 = (x ^ m3) * (y + 15);
    final p16 = (x ^ m4) * (y + 16);
    final p17 = (x ^ m5) * (y + 17);
    final even = p0 + p2 + p4 + p6 + p8 + p10 + p12 + p14 + p16;
    final odd = p17 ^ p15 ^ p13 ^ p11 ^ p9 ^ p7 ^ p5 ^ p3 ^ p1;
    to[i] =
        even * odd +
        p0 *
            p1 *
            p2 *
            p3 *
            p4 *
            p5 *
            p6 *
            p7 *
            p8 *
            p9 *
            p10 *
            p11 *
            p12 *
            p13 *
            p14 *
            p15 *
            p16 *
            p17;
  }
}

/// Each of these rounds once, but [by] is no number of 32 bits.
void singles(Float32List to, Float32List a, double by) {
  for (var i = 0; i < to.length; i++) {
    to[i] = to[i] * a[i];
  }
  for (var i = 0; i < to.length; i++) {
    to[i] = a[i] / 3 - to[i];
  }
  for (var i = 0; i < to.length; i++) {
    to[i] = -(to[i] + by * a[i]).abs();
  }
}

void roots(Float32List to, Float32List a) {
  for (var i = 0; i < to.length; i++) {
    to[i] = sqrt(a[i]);
  }
  for (var i = 0; i < to.length; i++) {
    to[i] = to[i] + sqrt(a[i] * 0.1);
  }
}

/// Nothing reads what a trip computes of [b].
void ignoring(Uint32List out, Int32List b, int k) {
  for (var i = 0; i < out.length; i++) {
    // ignore: unused_local_variable
    final unused = (out[i] == b[i] ? b[i] : k) >> 12;
    out[i] = out[i] + k + 1;
  }
}

void main() {
  const some = [1, -1, 127, -128, 32767, 65535, 0x7fffffff, 0x80000000];
  int number(int i) => some[i % 8] * (i ~/ 8 + 1) + 0x12345 * i;
  for (final length in [0, 3, 8, 21, 40]) {
    final numbers = List.generate(length, number);
    final a = Uint32List.fromList(numbers), b = Int32List.fromList(numbers);
    final words = Uint32List(length), long = List.filled(length, 0);
    shifted(words, a, b);
    shifted(long, a, b);
    print([for (final (i, n) in long.indexed) n & 0xffffffff == words[i]]);
    print(words);
    overflowing(words, a);
    print(words);
    turned(words, length);
    print(words);
    ignoring(words, b, length);
    print(words);
    final to = Int32List.fromList(numbers.reversed.toList());
    spilled(to, b, List.generate(6, (i) => number(7 * i)));
    print(to);
    final small = Int16List.fromList(numbers);
    halves(small, Int16List.fromList(to));
    print(small);
    shiftedHalves(small, Uint16List.fromList(numbers));
    print(small);
    final bytes = Uint8List.fromList(numbers);
    shiftedBytes(bytes, Int8List.fromList(to));
    print(bytes);
    final gapped = Uint8List.fromList(numbers);
    final gappedHalves = Uint16List.fromList(numbers);
    final gappedWords = Uint32List.fromList(numbers);
    final compared = Uint8List.fromList(numbers);
    gaps(gapped, gappedHalves, gappedWords, compared);
    print([gapped, gappedHalves, gappedWords, compared]);
    // A quarter and what single precision has to round.
    final reals = Float32List.fromList([for (final n in to) n / 1024 + 0.1]);
    final others = Float32List.fromList([for (final n in numbers) n / 4096]);
    singles(others, reals, 1.1);
    print([for (final x in others) x.toStringAsPrecision(9)]);
    roots(others, reals);
    print([for (final x in others) x.isNaN ? '-' : x.toStringAsPrecision(9)]);
  }
}
