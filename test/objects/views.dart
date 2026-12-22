// Views of the same bytes give what `dart:typed_data` declares for each width
// and byte order, whether the bytes stay in registers or not.
import 'dart:typed_data';

int bits(double value) => (ByteData(8)..setFloat64(0, value)).getInt64(0);

double single(int bits) =>
    (ByteData(4)..setUint32(0, bits, Endian.little)).getFloat32(
      0,
      Endian.little,
    );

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

void main() {
  print(bits(1.5).toRadixString(16));
  print(single(0x40490fdb));
  print(mixed(6).toRadixString(16));
  print(across(0x7fff_0000_0000_0000, 0x1234).toRadixString(16));
  print(swapped(0x01020384).toRadixString(16));
  print(fresh(4));
  final copy = Uint8List(24)..setRange(0, 24, Uint8List(24)..[23] = 9);
  copy.setRange(1, 24, copy);
  print(copy);
}
