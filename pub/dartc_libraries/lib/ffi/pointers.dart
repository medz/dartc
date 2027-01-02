part of 'ffi.dart';

Pointer<Never> get nullptr => ._(0);

/// Whether two objects are the same pointer or lanes, whose objects the compiler
/// makes where it needs one.
// ignore: unused_element
bool _areSameValue(Object a, Object b) => a is Pointer ? a._isSame(b) : a == b;

/// The address of [object], or 0 for what no pointer is.
// ignore: unused_element
int _addressIn(Object? object) => object is ForeignAddress ? object.address : 0;

/// An address of memory that no object of the program owns.
final class Pointer<T extends NativeType>._(@override final int address)
    implements SizedNativeType, ForeignAddress {
  factory fromAddress(int ptr) => ._(ptr);

  external static Pointer<NativeFunction<T>> fromFunction<T extends Function>(
    Function f, [
    Object? exceptionalReturn,
  ]);

  bool _isSame(Object other) =>
      this == other && other is Pointer<T> && other._has(this);
  bool _has(Object other) => other is Pointer<T>;

  Pointer<U> cast<U extends NativeType>() => ._(address);

  @override
  bool operator ==(Object other) =>
      other is Pointer && address == other.address;

  @override
  int get hashCode => address.hashCode;

  @override
  String toString() => 'Pointer: address=0x${address.toRadixString(16)}';
}

/// Memory at [address] for typed data. [finalizer] frees it with the last
/// object that uses it.
ByteBuffer _externalBuffer(
  int address,
  int length,
  Pointer<NativeFinalizerFunction>? finalizer,
  Pointer<Void>? token,
) {
  if (length < 0) throw RangeError.range(length, 0, null, 'length');
  if (finalizer == null) return bufferOf(.at(address, length));
  final owner = Object();
  Release(owner, finalizer.address, token?.address ?? address, length);
  return bufferOf(.at(address, length, owner));
}

extension PointerPointer<T extends NativeType> on Pointer<Pointer<T>> {
  Pointer<T> get value => ._(loadInt64(address));
  set value(Pointer<T> value) => store64(address, value.address);
  Pointer<T> operator [](int index) => ._(loadInt64(address + index * 8));
  void operator []=(int index, Pointer<T> value) =>
      store64(address + index * 8, value.address);

  @Deprecated('Use operator + instead')
  Pointer<Pointer<T>> elementAt(int index) => this + index;
  Pointer<Pointer<T>> operator +(int offset) => ._(address + offset * 8);
  Pointer<Pointer<T>> operator -(int offset) => ._(address - offset * 8);
}

extension AbiSpecificIntegerPointer<T extends AbiSpecificInteger>
    on Pointer<T> {
  int get value => this[0];
  set value(int value) => this[0] = value;

  int operator [](int index) {
    final at = address + index * _sizeOf<T>();
    return switch (_sizeOf<T>()) {
      1 => _isSigned<T>() ? loadInt8(at) : loadUint8(at),
      2 => _isSigned<T>() ? loadInt16(at) : loadUint16(at),
      4 => _isSigned<T>() ? loadInt32(at) : loadUint32(at),
      _ => loadInt64(at),
    };
  }

  void operator []=(int index, int value) {
    final at = address + index * _sizeOf<T>();
    switch (_sizeOf<T>()) {
      case 1:
        store8(at, value);
      case 2:
        store16(at, value);
      case 4:
        store32(at, value);
      default:
        store64(at, value);
    }
  }

  @Deprecated('Use operator + instead')
  Pointer<T> elementAt(int index) => this + index;
  Pointer<T> operator +(int offset) => ._(address + offset * _sizeOf<T>());
  Pointer<T> operator -(int offset) => ._(address - offset * _sizeOf<T>());
}

/// Gives and takes back memory of C.
abstract class Allocator._() {
  Pointer<T> allocate<T extends NativeType>(int byteCount, {int? alignment});
  void free(Pointer pointer);
}

extension AllocatorAlloc on Allocator {
  Pointer<T> call<T extends SizedNativeType>([int count = 1]) =>
      allocate<T>(_sizeOf<T>() * count);
}
