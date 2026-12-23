// Views of the same bytes give what `dart:typed_data` declares for each width
// and byte order, whether the bytes stay in registers or not.
import 'dart:typed_data';

int bits(double value) => (ByteData(8)..setFloat64(0, value)).getInt64(0);

double single(int bits) => (ByteData(
  4,
)..setUint32(0, bits, Endian.little)).getFloat32(0, Endian.little);

/// The last value that a loop leaves in each part.
int mixed(int n) {
  final data = ByteData(16);
  for (var i = 0; i < n; i++) {
    if (i.isEven) {
      data.setUint16(2, i, Endian.little);
    } else {
      data.setInt8(5, -i);
    }
    data.setUint32(8, data.getUint32(8, Endian.little) + i, Endian.little);
  }
  return data.getInt64(0, Endian.little) ^ data.getInt64(8, Endian.little);
}

/// A read across words that were written apart.
int across(int a, int b) {
  final data = ByteData(16)
    ..setInt64(0, a, Endian.little)
    ..setInt64(8, b, Endian.little);
  return data.getInt32(6, Endian.little);
}

int swapped(int n) {
  final list = Uint8List(4)..buffer.asUint32List()[0] = n;
  final first = list[0];
  list[0] = list[3];
  list[3] = first;
  return list.buffer.asInt32List()[0];
}

/// Each trip gets bytes of its own.
int fresh(int n) {
  var sum = 0;
  Uint8List? before;
  for (var i = 1; i <= n; i++) {
    final now = Uint8List(2);
    sum += now[0] + (before?[0] ?? 0);
    now[0] = i;
    before = now;
  }
  return sum;
}

/// Which comparisons hold for a word that has no sign.
int ranks(Uint32List words, int i) {
  final word = words[i], next = words[(i + 1) % words.length];
  var held = 0;
  if (word < 2) held += 1;
  if (word < 0x7fffffff) held += 2;
  if (5 < word) held += 4;
  if (word < 0) held += 8;
  if (word >>> 8 < 0x800000) held += 16;
  if (word < next) held += 32;
  if (word ^ next < 0x7fffffff) held += 64;
  if (-1 < word) held += 128;
  return held;
}

void main() {
  print(bits(1.5).toRadixString(16));
  print(single(0x40490fdb));
  print(mixed(6).toRadixString(16));
  print(across(0x7fff_0000_0000_0000, 0x1234).toRadixString(16));
  print(swapped(0x01020384).toRadixString(16));
  print(fresh(4));
  final words = Uint32List.fromList([1, 0x7fffffff, 0x80000000, 0xffffffff]);
  print([for (var i = 0; i < 4; i++) ranks(words, i)]);
  final copy = Uint8List(24)..setRange(0, 24, Uint8List(24)..[23] = 9);
  copy.setRange(1, 24, copy);
  print(copy);
}
