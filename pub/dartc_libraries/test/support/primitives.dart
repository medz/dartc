/// The operations of lib/primitives.dart for the Dart VM.
library;

import 'dart:ffi';
import 'dart:math' as math;
import 'dart:typed_data';

final class Storage<E>._(final List<Object?> _slots) {
  factory(int length) => Storage._(
    List.filled(length, switch (E) {
      const (int) => 0,
      const (double) => 0.0,
      const (bool) => false,
      _ => null,
    }),
  );

  int get length => _slots.length;
  E operator [](int index) => _slots[index] as E;
  void operator []=(int index, E value) => _slots[index] = value;

  bool isUnset(int index) => _slots[index] == null;

  void copy(int at, Storage<E> source, int start, int count) =>
      _slots.setRange(at, at + count, source._slots, start);

  void clear(int start, int end) => _slots.fillRange(start, end);
}

final class Bytes._(final Uint8List _bytes) {
  factory(int length) => Bytes._(Uint8List(length));

  factory at(int address, int length) =>
      Bytes._(Pointer<Uint8>.fromAddress(address).asTypedList(length));

  late final _data = ByteData.sublistView(_bytes);

  int get length => _bytes.length;

  int getInt8(int offset) => _data.getInt8(offset);
  int getUint8(int offset) => _bytes[offset];
  int getInt16(int offset) => _data.getInt16(offset, Endian.host);
  int getUint16(int offset) => _data.getUint16(offset, Endian.host);
  int getInt32(int offset) => _data.getInt32(offset, Endian.host);
  int getUint32(int offset) => _data.getUint32(offset, Endian.host);
  int getInt64(int offset) => _data.getInt64(offset, Endian.host);
  double getFloat32(int offset) => _data.getFloat32(offset, Endian.host);
  double getFloat64(int offset) => _data.getFloat64(offset, Endian.host);

  void set8(int offset, int value) => _bytes[offset] = value;
  void set16(int offset, int value) =>
      _data.setInt16(offset, value, Endian.host);
  void set32(int offset, int value) =>
      _data.setInt32(offset, value, Endian.host);
  void set64(int offset, int value) =>
      _data.setInt64(offset, value, Endian.host);
  void setFloat32(int offset, double value) =>
      _data.setFloat32(offset, value, Endian.host);
  void setFloat64(int offset, double value) =>
      _data.setFloat64(offset, value, Endian.host);

  void copy(int at, Bytes source, int start, int count) =>
      _bytes.setRange(at, at + count, source._bytes, start);

  void fill(int start, int end, int byte) => _bytes.fillRange(start, end, byte);
}

final _number = Bytes(8);

int doubleBits(double value) => (_number..setFloat64(0, value)).getInt64(0);
double doubleFromBits(int bits) => (_number..set64(0, bits)).getFloat64(0);
int singleBits(double value) => (_number..setFloat32(0, value)).getUint32(0);
double singleFromBits(int bits) => (_number..set32(0, bits)).getFloat32(0);

int truncated(double value) => value.truncate();

int multiplyHigh(int a, int b) =>
    ((BigInt.from(a).toUnsigned(64) * BigInt.from(b).toUnsigned(64)) >> 64)
        .toSigned(64)
        .toInt();

int leadingZeros(int value) => value < 0 ? 0 : 64 - value.bitLength;
int trailingZeros(int value) =>
    value == 0 ? 64 : (value & -value).toUnsigned(64).bitLength - 1;
int oneBits(int value) {
  var count = 0;
  for (var rest = value; rest != 0; rest &= rest - 1) {
    count++;
  }
  return count;
}

double squareRoot(double value) => math.sqrt(value);

int identityHash(Object object) => identityHashCode(object);

final _clock = Stopwatch()..start();
int monotonicNanoseconds() =>
    _clock.elapsedTicks * 1000000000 ~/ _clock.frequency;
int wallMicroseconds() => DateTime.now().microsecondsSinceEpoch;
