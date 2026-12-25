part of 'ffi.dart';

/// A view of memory of C in [_bytes] from [_offset] on. The compiler reads and
/// writes the fields that a subclass declares.
abstract final class _Compound(final Bytes _bytes, final int _offset)
    implements NativeType;

/// What [Struct.create] and [Union.create] call for a [T] of [size] bytes, with
/// null and 0 for the arguments that are left out.
// ignore: unused_element
T _create<T extends NativeType>(int size, TypedData? data, int offset) {
  if (data == null) return _compoundAt(.new(size), 0);
  final start = offset * data.elementSizeInBytes;
  RangeError.checkValidRange(start, start + size, data.lengthInBytes);
  return _compoundAt(bytesOf(data), start);
}

/// Fields one after the other, as C lays them out.
abstract base class Struct() extends _Compound implements SizedNativeType {
  this : super(.at(0, 0), 0);

  external static T create<T extends Struct>([TypedData typedData, int offset]);
}

/// Fields that all start at the same byte.
abstract base class Union() extends _Compound implements SizedNativeType {
  this : super(.at(0, 0), 0);

  external static T create<T extends Union>([TypedData typedData, int offset]);
}

/// Limits the alignment of the fields of a struct.
final class const Packed(final int memberAlignment);

extension StructPointer<T extends Struct> on Pointer<T> {
  T get ref => _compoundAt(.at(address, _sizeOf<T>()), 0);
  set ref(T value) => this[0] = value;

  T refWithFinalizer(
    Pointer<NativeFinalizerFunction> finalizer, {
    Pointer<Void>? token,
  }) => _compoundAt(
    bytesOf(
      _externalBuffer(address, _sizeOf<T>(), finalizer, token).asUint8List(),
    ),
    0,
  );

  T operator [](int index) =>
      _compoundAt(.at(address + index * _sizeOf<T>(), _sizeOf<T>()), 0);

  void operator []=(int index, T value) => Bytes.at(
    address + index * _sizeOf<T>(),
    _sizeOf<T>(),
  ).copy(0, value._bytes, value._offset, _sizeOf<T>());

  @Deprecated('Use operator + instead')
  Pointer<T> elementAt(int index) => this + index;
  Pointer<T> operator +(int offset) => ._(address + offset * _sizeOf<T>());
  Pointer<T> operator -(int offset) => ._(address - offset * _sizeOf<T>());
}

extension StructArray<T extends Struct> on Array<T> {
  T operator [](int index) => _compoundAt(_bytes, _at(index, _sizeOf<T>()));

  List<T> get elements => _ArrayElements(
    _length,
    (i) => _compoundAt(_bytes, _at(i, _sizeOf<T>())),
    (i, value) => _bytes.copy(
      _at(i, _sizeOf<T>()),
      value._bytes,
      value._offset,
      _sizeOf<T>(),
    ),
  );
}

extension UnionPointer<T extends Union> on Pointer<T> {
  T get ref => _compoundAt(.at(address, _sizeOf<T>()), 0);
  set ref(T value) => this[0] = value;

  T refWithFinalizer(
    Pointer<NativeFinalizerFunction> finalizer, {
    Pointer<Void>? token,
  }) => _compoundAt(
    bytesOf(
      _externalBuffer(address, _sizeOf<T>(), finalizer, token).asUint8List(),
    ),
    0,
  );

  T operator [](int index) =>
      _compoundAt(.at(address + index * _sizeOf<T>(), _sizeOf<T>()), 0);

  void operator []=(int index, T value) => Bytes.at(
    address + index * _sizeOf<T>(),
    _sizeOf<T>(),
  ).copy(0, value._bytes, value._offset, _sizeOf<T>());

  @Deprecated('Use operator + instead')
  Pointer<T> elementAt(int index) => this + index;
  Pointer<T> operator +(int offset) => ._(address + offset * _sizeOf<T>());
  Pointer<T> operator -(int offset) => ._(address - offset * _sizeOf<T>());
}

extension UnionArray<T extends Union> on Array<T> {
  T operator [](int index) => _compoundAt(_bytes, _at(index, _sizeOf<T>()));

  List<T> get elements => _ArrayElements(
    _length,
    (i) => _compoundAt(_bytes, _at(i, _sizeOf<T>())),
    (i, value) => _bytes.copy(
      _at(i, _sizeOf<T>()),
      value._bytes,
      value._offset,
      _sizeOf<T>(),
    ),
  );
}
