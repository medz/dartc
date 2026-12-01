// Bytes that move to another isolate without being copied again.
import 'dart:_heap/objects.dart' show dataAddress, usesNativeFinalizers;
import 'dart:_internal' show FinalizerEntry, reachabilityFence;
import 'dart:ffi' show Int64, Native, NativeFunction, Void;

@Native<Void Function(Int64, Int64, Int64)>(symbol: 'memcpy')
external void _copyBytes(int to, int from, int count);

@patch
abstract final class TransferableTypedData {
  @patch
  factory TransferableTypedData.fromList(List<TypedData> list) {
    // A list of its own, whose chunks stay the same in both passes.
    final chunks = List.of(list, growable: false);
    var length = 0;
    for (final data in chunks) {
      length += data.lengthInBytes;
    }
    final address = _allocate(length == 0 ? 1 : length);
    if (address == 0) throw OutOfMemoryError();
    final _TransferableTypedDataImpl result;
    try {
      result = _TransferableTypedDataImpl(address, length);
    } catch (_) {
      _free(address);
      rethrow;
    }
    result._countBytes();
    var at = address;
    for (final data in chunks) {
      _copyBytes(at, dataAddress(data), data.lengthInBytes);
      at += data.lengthInBytes;
    }
    return result;
  }
}

/// Bytes in memory of C, which belong to whatever isolate has this object
/// until they are materialized or sent.
final class _TransferableTypedDataImpl implements TransferableTypedData {
  final int _address, _length;
  FinalizerEntry? _entry;
  bool get _isGone => _entry == null;

  _TransferableTypedDataImpl(this._address, this._length) {
    usesNativeFinalizers();
    final free = Native.addressOf<NativeFunction<Void Function(Int64)>>(_free);
    _entry = FinalizerEntry.native(this, null, free.address, _address);
  }

  void _countBytes() {
    _entry!.setExternalSize(_length);
    reachabilityFence(this);
  }

  /// Gives ownership to the caller once it can accept the bytes.
  int _take() {
    _entry!
      ..function = 0
      ..setExternalSize(0);
    _entry = null;
    return _address;
  }

  ByteBuffer materialize() {
    if (_isGone) {
      throw ArgumentError(
        'Attempt to materialize object that was transferred already.',
      );
    }
    final bytes = Uint8List(_length);
    _copyBytes(dataAddress(bytes), _address, _length);
    final buffer = bytes.buffer;
    _free(_take());
    return buffer;
  }
}
