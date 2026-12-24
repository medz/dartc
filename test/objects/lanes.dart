// Loops over elements run several trips at once where no program can tell.
import 'dart:typed_data';

void change(Uint32List to, Uint32List from, int mask) {
  for (var i = 0; i < to.length; i++) {
    to[i] = from[i] ^ mask;
  }
}

void bytes(Uint8List to, Uint8List from, int add, int start) {
  for (var i = start; i < to.length; i++) {
    to[i] = (from[i] & 0x3f) + add;
  }
}

void halves(Int16List to, Int16List from) {
  for (var i = 0; i < to.length; i++) {
    to[i] = to[i] - from[i] | 1;
  }
}

void doubles(List<double> to, List<double> from, double by) {
  for (var i = 0; i < to.length; i++) {
    to[i] = to[i] * by - from[i] / by + 0.5;
  }
}

void words(List<int> to, List<int> from) {
  for (var i = 0; i < to.length; i++) {
    to[i] += from[i];
  }
}

int total(List<int> from, int sum) {
  for (var i = 0; i < from.length; i++) {
    sum += from[i];
  }
  return sum;
}

/// Neither list tells how long the other one is.
(int, int, int) bits(List<int> a, List<int> b) {
  var (all, any, odd) = (-1, 0, 5);
  for (var i = 0; i < a.length; i++) {
    all &= a[i] | 1;
    any |= b[i];
    odd ^= a[i];
  }
  return (all, any, odd);
}

/// Adds up what each trip replaces.
int replace(List<int> to, List<int> from) {
  var sum = 0;
  for (var i = 0; i < to.length; i++) {
    sum += to[i];
    to[i] = from[i];
  }
  return sum;
}

int bytesOf(Uint8List from, int total) {
  for (var i = 0; i < from.length; i++) {
    total += from[i];
  }
  return total;
}

int signedBytesOf(Int8List from) {
  var total = 0;
  for (var i = 0; i < from.length; i++) {
    total += from[i];
  }
  return total;
}

/// Two sums in one loop.
(int, int) halvesOf(Int16List from, Uint16List other) {
  var signed = 0, unsigned = 1;
  for (var i = 0; i < from.length; i++) {
    signed += from[i];
    unsigned += other[i];
  }
  return (unsigned, signed);
}

(int, int) unitsOf(Int32List from, Uint32List other) {
  var signed = 0, unsigned = 1;
  for (var i = 0; i < from.length; i++) {
    signed += from[i];
    unsigned += other[i];
  }
  return (unsigned, signed);
}

/// More words than there are registers for lanes.
void mix(Uint32List to, Uint32List s, List<int> m) {
  final m0 = m[0];
  final m1 = m[1];
  final m2 = m[2];
  final m3 = m[3];
  final m4 = m[4];
  final m5 = m[5];
  final m6 = m[6];
  final m7 = m[7];
  final m8 = m[8];
  final m9 = m[9];
  final m10 = m[10];
  final m11 = m[11];
  final m12 = m[12];
  final m13 = m[13];
  final m14 = m[14];
  final m15 = m[15];
  final m16 = m[16];
  final m17 = m[17];
  final m18 = m[18];
  final m19 = m[19];
  final m20 = m[20];
  final m21 = m[21];
  final m22 = m[22];
  final m23 = m[23];
  final m24 = m[24];
  final m25 = m[25];
  final m26 = m[26];
  final m27 = m[27];
  final m28 = m[28];
  final m29 = m[29];
  final m30 = m[30];
  final m31 = m[31];
  final m32 = m[32];
  final m33 = m[33];
  for (var i = 0; i < to.length; i++) {
    to[i] =
        ((((((((((((((((((((((((((((((((((s[i] ^ m0) + m1) ^ m2) + m3) ^ m4) + m5) ^ m6) + m7) ^ m8) + m9) ^ m10) + m11) ^
                                                                                            m12) +
                                                                                        m13) ^
                                                                                    m14) +
                                                                                m15) ^
                                                                            m16) +
                                                                        m17) ^
                                                                    m18) +
                                                                m19) ^
                                                            m20) +
                                                        m21) ^
                                                    m22) +
                                                m23) ^
                                            m24) +
                                        m25) ^
                                    m26) +
                                m27) ^
                            m28) +
                        m29) ^
                    m30) +
                m31) ^
            m32) +
        m33);
  }
}

int mixed(int word, List<int> m) {
  for (var i = 0; i < m.length; i++) {
    word = i.isEven ? word ^ m[i] : word + m[i];
  }
  return word & 0xffffffff;
}

/// Numbers whose bytes come in the other order. The last trip of the first can
/// fail.
int joined(ByteData from) {
  var total = 0;
  for (var at = 0; at < from.lengthInBytes; at += 4) {
    total += from.getUint32(at);
  }
  return total;
}

void turned(ByteData to, ByteData from) {
  for (var at = 0; at + 2 <= to.lengthInBytes; at += 2) {
    to.setUint16(at, from.getUint16(at));
  }
  for (var at = 0; at <= to.lengthInBytes - 8; at += 8) {
    to.setUint64(at, from.getUint64(at) + 1);
  }
}

String attempt(void Function() run) {
  try {
    run();
    return 'done';
  } on RangeError catch (error) {
    return 'range ${error.invalidValue}';
  }
}

void main() {
  // Each trip sees what the one before it stored if the views are shifted.
  for (final shift in [0, 1, 3, 4, 5]) {
    final all = Uint32List.fromList([for (var i = 0; i < 24; i++) i]);
    final later = Uint32List.sublistView(all, shift);
    final first = Uint32List.sublistView(all, 0, all.length - shift);
    change(later, first, 0x100);
    print('$shift ${all.join(' ')}');
    change(first, later, 1);
    print('  ${all.join(' ')}');
  }
  // What comes before a failure stays.
  final long = Uint32List(12);
  final short = Uint32List.fromList([for (var i = 1; i < 11; i++) i]);
  print('${attempt(() => change(long, short, 0))} $long');

  final narrow = Uint8List(37);
  final source = Uint8List.fromList([for (var i = 0; i < 37; i++) 7 * i]);
  bytes(narrow, source, 250, 2);
  print(narrow);
  print(attempt(() => bytes(narrow, source, 0, -1)));

  final pairs = Int16List.fromList([for (var i = 0; i < 11; i++) 4000 * i]);
  final other = Int16List.fromList([for (var i = 0; i < 11; i++) -3000 * i]);
  halves(pairs, other);
  print(pairs);

  final reals = [for (var i = 0; i < 7; i++) i / 2];
  doubles(reals, [for (var i = 0; i < 7; i++) i - 3.0], 2);
  print(reals);
  doubles(reals, reals, -4);
  print(reals);

  final sums = List<int>.filled(9, -1);
  words(sums, [for (var i = 0; i < 9; i++) i << 60]);
  print(sums);
  words(sums, sums);
  print(sums);

  // The sums of all lengths up to two trips and more, which wrap around.
  final large = [for (var i = 1; i < 21; i++) i << 59];
  print([for (var n = 0; n < 21; n++) total(large.sublist(0, n), n) >> 59]);
  print([for (var n = 0; n < 21; n++) total(large.sublist(0, n), n) & 63]);
  final some = [for (var i = 0; i < 7; i++) 6 << i];
  print(bits(some, some));
  print(attempt(() => bits(large, some)));
  print('${replace(sums, large)} $sums');

  // Every length up to two trips and one more, with the least and most of each.
  for (final length in [0, 1, 15, 16, 17, 33, 40]) {
    final some = Uint8List.fromList([
      for (var i = 0; i < length; i++) i.isEven ? 255 : 128 + i,
    ]);
    final long = [for (var i = 0; i < length; i++) 0x8000000080008000 + i];
    final halves = Uint16List.fromList(long), units = Uint32List.fromList(long);
    print([
      length,
      bytesOf(some, -5),
      signedBytesOf(Int8List.sublistView(some)),
      halvesOf(Int16List.sublistView(halves), halves),
      unitsOf(Int32List.sublistView(units), units),
    ]);
  }

  // The bytes 1 to n, from an odd address on.
  final row = Uint8List.fromList([for (var i = 0; i < 62; i++) i]);
  for (final length in [0, 4, 16, 20, 36, 60]) {
    print(joined(ByteData.sublistView(row, 1, 1 + length)));
  }
  print(attempt(() => joined(ByteData.sublistView(row, 1, 55))));
  final turns = Uint8List(43);
  turned(ByteData.sublistView(turns), ByteData.sublistView(row, 1));
  print(turns);

  final masks = [
    for (var i = 0; i < 34; i++) 0x9e3779b9 * (i + 1) & 0xffffffff,
  ];
  final out = Uint32List(13);
  mix(out, Uint32List.fromList([for (var i = 0; i < 13; i++) i]), masks);
  print([for (var i = 0; i < 13; i++) out[i] == mixed(i, masks)]);
}
