part of 'internal.dart';

/// Bytes that move to another isolate without a copy.
abstract final class TransferableTypedData {
  factory TransferableTypedData.fromList(List<TypedData> list) =
      _Transferable.of;

  ByteBuffer materialize();
}

/// The [_length] bytes at [_address], in memory of C that belongs to one object
/// at a time. A message takes them from the object that it copies.
final class _Transferable._(final int _address, final int _length)
    implements TransferableTypedData {
  /// Frees the bytes once this dies. No bytes are here when it is not due.
  Release? _release;

  factory of(List<TypedData> list) {
    var length = 0;
    for (final data in list) {
      length += data.lengthInBytes;
    }
    final address = allocateMemory(length + 1);
    if (address == 0) throw const OutOfMemoryError();
    final target = Bytes.at(address, length);
    var at = 0;
    for (final data in list) {
      final count = data.lengthInBytes;
      target.copy(at, bytesOf(data.buffer), data.offsetInBytes, count);
      at += count;
    }
    return _Transferable._(address, length)..take();
  }

  /// The bytes are from now on those of this object.
  void take() =>
      _release = Release(this, freeFunction(), _address, _length + 1);

  /// The bytes are from now on another's.
  void give() {
    check();
    _release!.cancel();
    _release = null;
  }

  void check() {
    if (_release == null) {
      throw ArgumentError('The bytes were transferred or materialized before.');
    }
  }

  @override
  ByteBuffer materialize() {
    give();
    final bytes = Bytes(_length)
      ..copy(0, Bytes.at(_address, _length), 0, _length);
    freeMemory(_address);
    return bufferOf(bytes);
  }

  /// Frees what the [length] bytes of copies at [address] took.
  static void refuse(int address, int length) {
    for (var at = address; at < address + length;) {
      final object = valueOf(at);
      if (object is _Transferable) freeMemory(object._address);
      at += _aligned(objectSize(at));
    }
  }
}
