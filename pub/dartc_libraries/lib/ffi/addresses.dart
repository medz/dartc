part of 'ffi.dart';

// The compiler resolves these. An address is an argument of a leaf call, which
// uses it before the memory can move.

extension Int8ListAddress on Int8List {
  external Pointer<Int8> get address;
}

extension Int16ListAddress on Int16List {
  external Pointer<Int16> get address;
}

extension Int32ListAddress on Int32List {
  external Pointer<Int32> get address;
}

extension Int64ListAddress on Int64List {
  external Pointer<Int64> get address;
}

extension Uint8ListAddress on Uint8List {
  external Pointer<Uint8> get address;
}

extension Uint16ListAddress on Uint16List {
  external Pointer<Uint16> get address;
}

extension Uint32ListAddress on Uint32List {
  external Pointer<Uint32> get address;
}

extension Uint64ListAddress on Uint64List {
  external Pointer<Uint64> get address;
}

extension Float32ListAddress on Float32List {
  external Pointer<Float> get address;
}

extension Float64ListAddress on Float64List {
  external Pointer<Double> get address;
}

extension ArrayAddress<T extends NativeType> on Array<T> {
  external Pointer<T> get address;
}

extension StructAddress<T extends Struct> on T {
  external Pointer<T> get address;
}

extension UnionAddress<T extends Union> on T {
  external Pointer<T> get address;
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
