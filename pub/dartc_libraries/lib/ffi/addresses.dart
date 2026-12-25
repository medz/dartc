part of 'ffi.dart';

// An address is an argument of a call. The compiler keeps the memory of the
// object alive until that returns.

Bytes _memoryUnder(TypedData data) => bytesOf(data.buffer);
int _startOf(TypedData data) =>
    addressOf(_memoryUnder(data)) + data.offsetInBytes;

extension Int8ListAddress on Int8List {
  Pointer<Int8> get address => ._(_startOf(this));
}

extension Int16ListAddress on Int16List {
  Pointer<Int16> get address => ._(_startOf(this));
}

extension Int32ListAddress on Int32List {
  Pointer<Int32> get address => ._(_startOf(this));
}

extension Int64ListAddress on Int64List {
  Pointer<Int64> get address => ._(_startOf(this));
}

extension Uint8ListAddress on Uint8List {
  Pointer<Uint8> get address => ._(_startOf(this));
}

extension Uint16ListAddress on Uint16List {
  Pointer<Uint16> get address => ._(_startOf(this));
}

extension Uint32ListAddress on Uint32List {
  Pointer<Uint32> get address => ._(_startOf(this));
}

extension Uint64ListAddress on Uint64List {
  Pointer<Uint64> get address => ._(_startOf(this));
}

extension Float32ListAddress on Float32List {
  Pointer<Float> get address => ._(_startOf(this));
}

extension Float64ListAddress on Float64List {
  Pointer<Double> get address => ._(_startOf(this));
}

extension ArrayAddress<T extends NativeType> on Array<T> {
  Pointer<T> get address => ._(addressOf(_bytes) + _offset);
}

extension StructAddress<T extends Struct> on T {
  Pointer<T> get address => ._(addressOf(_bytes) + _offset);
}

extension UnionAddress<T extends Union> on T {
  Pointer<T> get address => ._(addressOf(_bytes) + _offset);
}

// A number has no address, but the field or element that holds it does. The
// compiler calls one of these in place of the getters below.

// ignore: unused_element
Pointer<Never> _addressInCompound(_Compound compound, int offset) =>
    ._(addressOf(compound._bytes) + compound._offset + offset);

// ignore: unused_element
Pointer<Never> _addressInArray(Array array, int index, int size) =>
    ._(addressOf(array._bytes) + array._at(index, size));

// ignore: unused_element
Pointer<Never> _addressInList(TypedData list, int index) {
  final size = list.elementSizeInBytes;
  RangeError.checkValidIndex(index, list, null, list.lengthInBytes ~/ size);
  return ._(_startOf(list) + index * size);
}

extension IntAddress on int {
  external Pointer<Never> get address;
}

extension DoubleAddress on double {
  external Pointer<Never> get address;
}

extension BoolAddress on bool {
  external Pointer<Never> get address;
}
