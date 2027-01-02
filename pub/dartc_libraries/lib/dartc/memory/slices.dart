part of '../memory.dart';

/// A pointer and how many values it has from there on. An index that is not below
/// [length] throws an [IndexError]. Where it cannot be, `slice.start[i]` does
/// without that.
///
/// This is two numbers and no list, so that functions without the heap can use
/// it. `slice.start.asTypedList(slice.length)` is a list of the same memory.
extension type const Slice<T extends SizedNativeType>._(
  (Pointer<T>, int) _parts,
) {
  const new(Pointer<T> start, int length) : this._((start, length));

  Pointer<T> get start => _parts.$1;
  int get length => _parts.$2;

  /// The values from [from] on up to [to], in the same memory.
  Slice<T> range(int from, [int? to]) {
    final end = RangeError.checkValidRange(from, to, length);
    return Slice(
      .fromAddress(start.address + from * _widthOf<T>()),
      end - from,
    );
  }

  /// Copies all values of [from] to the first ones here, as if they were read
  /// before one is written.
  void copyFrom(Slice<T> from) {
    if (from.length > length) throw RangeError.range(from.length, 0, length);
    machine.moveBytes(
      start.address,
      from.start.address,
      from.length * _widthOf<T>(),
    );
  }

  /// Writes zero to each byte.
  void clear() => start.clear(length);

  int _in(int index) => index >= 0 && index < length
      ? index
      : throw IndexError.withLength(index, length);
}

extension ClearedPointer<T extends SizedNativeType> on Pointer<T> {
  /// Writes zero to each byte of [count] values.
  void clear([int count = 1]) =>
      machine.fillBytes(address, 0, count * _widthOf<T>());
}

extension Int8Slice on Slice<Int8> {
  int operator [](int index) => start[_in(index)];
  void operator []=(int index, int value) {
    start[_in(index)] = value;
  }
}

extension Int16Slice on Slice<Int16> {
  int operator [](int index) => start[_in(index)];
  void operator []=(int index, int value) {
    start[_in(index)] = value;
  }
}

extension Int32Slice on Slice<Int32> {
  int operator [](int index) => start[_in(index)];
  void operator []=(int index, int value) {
    start[_in(index)] = value;
  }
}

extension Int64Slice on Slice<Int64> {
  int operator [](int index) => start[_in(index)];
  void operator []=(int index, int value) {
    start[_in(index)] = value;
  }
}

extension Uint8Slice on Slice<Uint8> {
  int operator [](int index) => start[_in(index)];
  void operator []=(int index, int value) {
    start[_in(index)] = value;
  }
}

extension Uint16Slice on Slice<Uint16> {
  int operator [](int index) => start[_in(index)];
  void operator []=(int index, int value) {
    start[_in(index)] = value;
  }
}

extension Uint32Slice on Slice<Uint32> {
  int operator [](int index) => start[_in(index)];
  void operator []=(int index, int value) {
    start[_in(index)] = value;
  }
}

extension Uint64Slice on Slice<Uint64> {
  int operator [](int index) => start[_in(index)];
  void operator []=(int index, int value) {
    start[_in(index)] = value;
  }
}

extension FloatSlice on Slice<Float> {
  double operator [](int index) => start[_in(index)];
  void operator []=(int index, double value) {
    start[_in(index)] = value;
  }
}

extension DoubleSlice on Slice<Double> {
  double operator [](int index) => start[_in(index)];
  void operator []=(int index, double value) {
    start[_in(index)] = value;
  }
}

extension BoolSlice on Slice<Bool> {
  bool operator [](int index) => start[_in(index)];
  void operator []=(int index, bool value) {
    start[_in(index)] = value;
  }
}

extension PointerSlice<T extends NativeType> on Slice<Pointer<T>> {
  Pointer<T> operator [](int index) => start[_in(index)];
  void operator []=(int index, Pointer<T> value) {
    start[_in(index)] = value;
  }
}

extension StructSlice<T extends Struct> on Slice<T> {
  // ignore: non_constant_type_argument
  T operator [](int index) => start[_in(index)];
  void operator []=(int index, T value) {
    start[_in(index)] = value;
  }
}

extension UnionSlice<T extends Union> on Slice<T> {
  // ignore: non_constant_type_argument
  T operator [](int index) => start[_in(index)];
  void operator []=(int index, T value) {
    start[_in(index)] = value;
  }
}
