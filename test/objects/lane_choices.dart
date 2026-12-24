// Loops that choose between elements run several trips at once where no
// program can tell.
import 'dart:typed_data';

/// The greatest and the least of both, which start as the first two are.
(int, int) ends(List<int> from, int most, int least) {
  for (var i = 0; i < from.length; i++) {
    final v = from[i];
    if (v > most) most = v;
    if (v < least) least = v;
  }
  return (most, least);
}

int most(List<int> from, int start) {
  var most = start;
  for (var i = 0; i < from.length; i++) {
    if (most < from[i]) most = from[i];
  }
  return most;
}

int mostByte(Uint8List from, int start) {
  var most = start;
  for (var i = 0; i < from.length; i++) {
    if (from[i] > most) most = from[i];
  }
  return most;
}

int leastHalf(Int16List from, int start) {
  var least = start;
  for (var i = 0; i < from.length; i++) {
    if (from[i] < least) least = from[i];
  }
  return least;
}

int leastUnit(Uint32List from, int start) {
  var least = start;
  for (var i = 0; i < from.length; i++) {
    if (from[i] < least) least = from[i];
  }
  return least;
}

void clamp(Uint8List to, Int16List from) {
  for (var i = 0; i < to.length; i++) {
    final v = from[i];
    to[i] = v < 0
        ? 0
        : v > 255
        ? 255
        : v;
  }
}

void limit(Int16List to, Int16List from, int low, int high) {
  for (var i = 0; i < to.length; i++) {
    final v = from[i];
    to[i] = v < low
        ? low
        : v > high
        ? high
        : v;
  }
}

void limitDoubles(List<double> to, List<double> from, double high) {
  for (var i = 0; i < to.length; i++) {
    final v = from[i];
    to[i] = v < high ? v : high;
  }
}

/// How many are above [low] and at most [high], and how often one is [same].
(int, int) count(Uint32List from, int low, int high, int same) {
  var between = 0, equal = 0;
  for (var i = 0; i < from.length; i++) {
    final v = from[i];
    if (v > low && v <= high) between++;
    if (v == same) equal += 2;
  }
  return (between, equal);
}

int countBytes(Uint8List from, int low) {
  var above = 0;
  for (var i = 0; i < from.length; i++) {
    if (from[i] > low) above++;
  }
  return above;
}

/// Adds up the elements of both that are not below [low].
int above(Int32List from, Int32List other, int low) {
  var sum = 0;
  for (var i = 0; i < from.length; i++) {
    if (from[i] >= low) sum += from[i];
    sum += other[i];
  }
  return sum;
}

/// The bits that all elements, any or an odd number of them have.
(int, int, int) bits(Int8List from, int start) {
  var (all, any, odd) = (start, start, start);
  for (var i = 0; i < from.length; i++) {
    all &= from[i];
  }
  for (var i = 0; i < from.length; i++) {
    any |= from[i];
  }
  for (var i = 0; i < from.length; i++) {
    odd ^= from[i];
  }
  return (all, any, odd);
}

/// More limits than there are registers for lanes.
void steps(List<double> to, List<double> from, List<double> m) {
  final a0 = m[0];
  final a1 = m[1];
  final a2 = m[2];
  final a3 = m[3];
  final a4 = m[4];
  final a5 = m[5];
  final a6 = m[6];
  final a7 = m[7];
  final a8 = m[8];
  final a9 = m[9];
  final a10 = m[10];
  final a11 = m[11];
  final a12 = m[12];
  final a13 = m[13];
  final a14 = m[14];
  final a15 = m[15];
  final a16 = m[16];
  final a17 = m[17];
  final a18 = m[18];
  final a19 = m[19];
  final a20 = m[20];
  final a21 = m[21];
  final a22 = m[22];
  final a23 = m[23];
  final a24 = m[24];
  final a25 = m[25];
  final a26 = m[26];
  final a27 = m[27];
  final a28 = m[28];
  final a29 = m[29];
  final a30 = m[30];
  final a31 = m[31];
  final a32 = m[32];
  final a33 = m[33];
  final a34 = m[34];
  final a35 = m[35];
  for (var i = 0; i < to.length; i++) {
    var v = from[i];
    v = v < a0 ? v + a1 : v - a2;
    v = v < a3 ? v + a4 : v - a5;
    v = v < a6 ? v + a7 : v - a8;
    v = v < a9 ? v + a10 : v - a11;
    v = v < a12 ? v + a13 : v - a14;
    v = v < a15 ? v + a16 : v - a17;
    v = v < a18 ? v + a19 : v - a20;
    v = v < a21 ? v + a22 : v - a23;
    v = v < a24 ? v + a25 : v - a26;
    v = v < a27 ? v + a28 : v - a29;
    v = v < a30 ? v + a31 : v - a32;
    v = v < a33 ? v + a34 : v - a35;
    to[i] = v;
  }
}

double stepped(double v, List<double> m) {
  for (var i = 0; i < m.length; i += 3) {
    v += v < m[i] ? m[i + 1] : -m[i + 2];
  }
  return v;
}

void main() {
  // Every length around the trips of one and of four vectors.
  for (final length in [0, 3, 9, 17, 33, 70, 131]) {
    final words = [for (var i = 0; i < length; i++) (i * 37 % 101 - 50) << 40];
    final some = [for (var i = 0; i < length; i++) i * 7919 % 65536];
    final bytes = Uint8List.fromList(some), halves = Int16List.fromList(some);
    final units = Uint32List.fromList([for (final v in some) v * 65537]);
    print([length, ends(words, 5, -5), most(words, 1 << 62), most(words, -7)]);
    // A start that is no element lies outside of what a lane can hold.
    print([
      for (final start in [-1, 0, 200, 256]) mostByte(bytes, start),
    ]);
    print([
      for (final start in [-40000, 0, 40000]) leastHalf(halves, start),
    ]);
    print([
      for (final start in [-1, 0x7fffffff, 0xffffffff, 1 << 40])
        leastUnit(units, start),
    ]);
    print([
      count(units, 0, 0x7fffffff, 7919 * 65537),
      count(units, -1, 0xffffffff, -1),
      count(units, 0x7fffffff, 1 << 32, 0),
      countBytes(bytes, 127),
      countBytes(bytes, 300),
    ]);
    final signed = Int32List.sublistView(units);
    print([
      for (final low in [-1 << 40, -9, 0]) above(signed, signed, low),
    ]);
    final small = Int8List.sublistView(bytes);
    print([bits(small, -1), bits(small, 0), bits(small, 0x1234)]);
  }

  final halves = Int16List.fromList([
    for (var i = 0; i < 35; i++) (i - 17) * 1000 ~/ (i % 5 + 1),
  ]);
  final bytes = Uint8List(35), limited = Int16List(35);
  clamp(bytes, halves);
  print(bytes);
  limit(limited, halves, -300, 5000);
  print(limited);
  // Only the low part of a limit is stored, and all of it is compared.
  limit(limited, halves, -70000, 70001);
  print(limited);
  limit(limited, halves, 70001, 70002);
  print(limited);

  final doubles = List.filled(7, 0.0);
  limitDoubles(doubles, [
    -0.0,
    0.0,
    double.nan,
    1.5,
    2,
    double.infinity,
    -3,
  ], 0);
  print(doubles);
  limitDoubles(doubles, [-0.0, 0, 1, 2, 3, 4, 5], double.nan);
  print(doubles);

  final from = [for (var i = 0; i < 9; i++) i * 8.0 - 32];
  final limits = [for (var i = 0; i < 36; i++) (i * 11 % 36 - 9).toDouble()];
  final to = List.filled(9, 0.0);
  steps(to, from, limits);
  print([for (var i = 0; i < 9; i++) to[i] == stepped(from[i], limits)]);
}
