part of 'internal.dart';

/// Bytes that move to another isolate without a copy.
abstract final class TransferableTypedData {
  factory fromList(List<TypedData> list) = _Transferable.of;

  ByteBuffer materialize();
}

/// The [_length] bytes at [_address], in memory of C that belongs to one object
/// at a time. A message takes them from the object that it copies. The buffer of
/// [materialize] keeps this alive, and with it the bytes.
final class _Transferable._(final int _length)
    implements TransferableTypedData, Handed {
  var _address = 0;
  var _isMaterialized = false;

  /// Frees the bytes once this dies. No bytes are here when it is not due.
  Release? _release;

  factory of(List<TypedData> list) {
    var length = 0;
    for (final data in list) {
      length += data.lengthInBytes;
    }
    // The collector runs with the next object if these bytes make that due. What
    // it frees then can serve for them.
    addExternalBytes(length + 1);
    final result = _Transferable._(length);
    final address = allocateMemory(length + 1);
    addExternalBytes(-length - 1);
    if (address == 0) throw const OutOfMemoryError();
    final target = Bytes.at(address, length);
    var at = 0;
    for (final data in list) {
      final count = data.lengthInBytes;
      target.copy(at, bytesOf(data), 0, count);
      at += count;
    }
    return result
      .._address = address
      ..take();
  }

  /// The bytes are from now on those of this object.
  void take() =>
      _release = Release(this, freeFunction(), _address, _length + 1);

  /// The bytes are from now on another's, after a [check].
  void give() {
    _release!.cancel();
    _release = null;
  }

  void check() {
    if (_isMaterialized || _release == null) {
      throw ArgumentError('The bytes were transferred or materialized before.');
    }
  }

  @override
  ByteBuffer materialize() {
    check();
    _isMaterialized = true;
    return bufferOf(Bytes.at(_address, _length, this));
  }

  /// Frees what the [length] bytes of copies at [address] took, and the blocks.
  static void refuse(int address, int length) {
    if (length == 0) return;
    final objects = address + objectsStart;
    var note = objects + loadInt64(address);
    for (; note < address + length; note += wordBytes) {
      final word = loadInt64(note);
      final kind = word & kindMask;
      if (kind == isBlock) {
        freeMemory(loadInt64(objects + word - kind + _Block._memory));
      }
      if (kind != isTransferable) continue;
      final object = valueOf(objects + word - isTransferable);
      freeMemory((object! as _Transferable)._address);
    }
  }
}
