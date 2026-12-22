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

  void clear(int start, int end) =>
      copy(start, Storage(end - start), 0, end - start);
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

  void copyText(int at, String from, int start, int count) {
    final width = isNarrow(from) ? 1 : 2;
    for (var i = 0; i < count; i++) {
      final unit = from.codeUnitAt(start + i);
      width == 1 ? set8(at + i, unit) : set16(at + 2 * i, unit);
    }
  }

  void fill(int start, int end, int byte) => _bytes.fillRange(start, end, byte);
}

final class NarrowText._(final Uint8List _units) {
  factory(int length) => NarrowText._(Uint8List(length));

  int operator [](int index) => _units[index];
  void operator []=(int index, int unit) {
    assert(unit >>> 8 == 0);
    _units[index] = unit;
  }

  void fill(int start, int end, int unit) => _units.fillRange(start, end, unit);

  void setWord(int index, int word) =>
      ByteData.sublistView(_units).setInt64(index, word, Endian.host);

  void copy(int at, NarrowText from, int start, int count) =>
      _units.setRange(at, at + count, from._units, start);

  void copyText(int at, String from, int start, int count) {
    for (var i = 0; i < count; i++) {
      this[at + i] = from.codeUnitAt(start + i);
    }
  }

  void copyBytes(int at, Bytes from, int start, int count) =>
      _units.setRange(at, at + count, from._bytes, start);

  String finish() => String.fromCharCodes(_units);
}

final class WideText._(final Uint16List _units) {
  factory(int length) => WideText._(Uint16List(length));

  int operator [](int index) => _units[index];
  void operator []=(int index, int unit) {
    assert(unit >>> 16 == 0);
    _units[index] = unit;
  }

  void fill(int start, int end, int unit) => _units.fillRange(start, end, unit);

  void copy(int at, WideText from, int start, int count) =>
      _units.setRange(at, at + count, from._units, start);

  void copyText(int at, String from, int start, int count) {
    for (var i = 0; i < count; i++) {
      _units[at + i] = from.codeUnitAt(start + i);
    }
  }

  void copyBytes(int at, Bytes from, int start, int count) {
    for (var i = 0; i < count; i++) {
      _units[at + i] = from.getUint16(start + 2 * i);
    }
  }

  String finish() {
    assert(_units.any((unit) => unit > 0xff));
    return String.fromCharCodes(_units);
  }
}

bool isNarrow(String text) => text.codeUnits.every((unit) => unit < 0x100);

int narrowUnitAt(String text, int index) => text.codeUnitAt(index);
int wideUnitAt(String text, int index) => text.codeUnitAt(index);

int textWordAt(String text, int offset) {
  final width = isNarrow(text) ? 1 : 2, word = Bytes(8);
  for (var i = 0; i < 8; i += width) {
    final unit = text.codeUnitAt((offset + i) ~/ width);
    width == 1 ? word.set8(i, unit) : word.set16(i, unit);
  }
  return word.getInt64(0);
}

final _number = Bytes(8);

int doubleBits(double value) => (_number..setFloat64(0, value)).getInt64(0);
double doubleFromBits(int bits) => (_number..set64(0, bits)).getFloat64(0);
int singleBits(double value) => (_number..setFloat32(0, value)).getUint32(0);
double singleFromBits(int bits) => (_number..set32(0, bits)).getFloat32(0);

int truncated(double value) => value.isNaN
    ? 0
    : value.clamp(-double.maxFinite, double.maxFinite).truncate();

int multiplyHigh(int a, int b) =>
    ((BigInt.from(a).toUnsigned(64) * BigInt.from(b).toUnsigned(64)) >> 64)
        .toSigned(64)
        .toInt();

int leadingZeros(int value) => value < 0 ? 0 : 64 - value.bitLength;
int trailingZeros(int value) => oneBits((value & -value) - 1);
int oneBits(int value) {
  var count = 0;
  for (var rest = value; rest != 0; rest &= rest - 1) {
    count++;
  }
  return count;
}

double squareRoot(double value) => math.sqrt(value);
double exponential(double value) => math.exp(value);
double logarithm(double value) => math.log(value);
double power(double base, double exponent) =>
    math.pow(base, exponent).toDouble();
double sine(double radians) => math.sin(radians);
double cosine(double radians) => math.cos(radians);
double tangent(double radians) => math.tan(radians);
double arcSine(double value) => math.asin(value);
double arcCosine(double value) => math.acos(value);
double arcTangent(double value) => math.atan(value);
double arcTangent2(double y, double x) => math.atan2(y, x);

bool fillRandom(Bytes bytes) {
  final random = math.Random.secure();
  for (var i = 0; i < bytes.length; i++) {
    bytes.set8(i, random.nextInt(256));
  }
  return true;
}

int identityHash(Object object) => identityHashCode(object);
int classTag(Object object) => object.runtimeType.hashCode;
String instanceText(Object object) => "Instance of '${object.runtimeType}'";

final class WeakSlot<T extends Object>._(final WeakReference<T> _reference) {
  factory(T target) => WeakSlot._(WeakReference(target));

  T? get target => _reference.target;
}

final class Ephemeron<K extends Object, V extends Object>._(
  final WeakReference<K> _key,
) {
  final _value = Expando<V>();

  factory(K key, V value) =>
      Ephemeron._(WeakReference(key)).._value[key] = value;

  K? get key => _key.target;
  V? get value => switch (key) {
    final key? => _value[key],
    null => null,
  };
  set value(V? value) => _value[key!] = value;
}

final _clock = Stopwatch()..start();
int monotonicNanoseconds() =>
    _clock.elapsedTicks * 1000000000 ~/ _clock.frequency;
int wallMicroseconds() => DateTime.now().microsecondsSinceEpoch;
