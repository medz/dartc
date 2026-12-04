import 'dart:_heap/machine.dart' show addressOf;
import 'dart:_heap/objects.dart'
    show
        loadInt8,
        loadUint8,
        loadInt16,
        loadUint16,
        loadInt32,
        loadUint32,
        loadInt64,
        loadFloat32,
        loadFloat64,
        storeUint8,
        storeUint16,
        storeUint32,
        storeInt64,
        storeFloat32,
        storeFloat64;
import 'dart:_internal' show reachabilityFence;
import 'dart:ffi' show IntPtr, Native, Size;

@Native<IntPtr Function(IntPtr, IntPtr, Size)>(symbol: 'memmove', isLeaf: true)
external int _moveMemory(int target, int source, int length);

@patch
class _TypedListBase {
  @patch
  int get length => throw UnsupportedError('This typed data');

  @patch
  void _setClampedRange(
    int start,
    int count,
    _TypedListBase from,
    int skipOffset,
  ) {
    final to = this as List<int>, values = from as List<int>;
    for (var i = 0; i < count; i++) {
      to[start + i] = values[skipOffset + i];
    }
  }

  /// Copies elements of [size] bytes, which may overlap.
  void _move(int start, int count, _TypedListBase from, int skip, int size) {
    final source = from._typedData, target = _typedData;
    final first = from.offsetInBytes + skip * size;
    final to = offsetInBytes + start * size, bytes = count * size;
    if (source._isOutside || target._isOutside) {
      _moveMemory(target._start + to, source._start + first, bytes);
      reachabilityFence(from);
      reachabilityFence(this);
      return;
    }
    final isBackward = first < to;
    var copied = 0;
    for (; copied + 8 <= bytes; copied += 8) {
      final at = isBackward ? bytes - 8 - copied : copied;
      storeInt64(target, to + at, loadInt64(source, first + at));
    }
    for (; copied < bytes; copied++) {
      final at = isBackward ? bytes - 1 - copied : copied;
      storeUint8(target, to + at, loadUint8(source, first + at));
    }
  }

  @patch
  void _memMove1(int start, int count, _TypedListBase from, int skipCount) =>
      _move(start, count, from, skipCount, 1);

  @patch
  void _memMove2(int start, int count, _TypedListBase from, int skipCount) =>
      _move(start, count, from, skipCount, 2);

  @patch
  void _memMove4(int start, int count, _TypedListBase from, int skipCount) =>
      _move(start, count, from, skipCount, 4);

  @patch
  void _memMove8(int start, int count, _TypedListBase from, int skipCount) =>
      _move(start, count, from, skipCount, 8);

  @patch
  void _memMove16(int start, int count, _TypedListBase from, int skipCount) =>
      _move(start, count, from, skipCount, 16);
}

@patch
class _TypedList {
  /// Where the first byte is.
  int get _start => addressOf(this) + 24;

  /// Whether the bytes live outside the Dart heap.
  bool get _isOutside => false;

  @patch
  int _getInt8(int offsetInBytes) => loadInt8(this, offsetInBytes);
  @patch
  void _setInt8(int offsetInBytes, int value) =>
      _setUint8(offsetInBytes, value);

  @patch
  int _getUint8(int offsetInBytes) => loadUint8(this, offsetInBytes);
  @patch
  void _setUint8(int offsetInBytes, int value) =>
      storeUint8(this, offsetInBytes, value);

  @patch
  int _getInt16(int offsetInBytes) => loadInt16(this, offsetInBytes);
  @patch
  void _setInt16(int offsetInBytes, int value) =>
      _setUint16(offsetInBytes, value);

  @patch
  int _getUint16(int offsetInBytes) => loadUint16(this, offsetInBytes);
  @patch
  void _setUint16(int offsetInBytes, int value) =>
      storeUint16(this, offsetInBytes, value);

  @patch
  int _getInt32(int offsetInBytes) => loadInt32(this, offsetInBytes);
  @patch
  void _setInt32(int offsetInBytes, int value) =>
      _setUint32(offsetInBytes, value);

  @patch
  int _getUint32(int offsetInBytes) => loadUint32(this, offsetInBytes);
  @patch
  void _setUint32(int offsetInBytes, int value) =>
      storeUint32(this, offsetInBytes, value);

  @patch
  int _getInt64(int offsetInBytes) => loadInt64(this, offsetInBytes);
  @patch
  void _setInt64(int offsetInBytes, int value) =>
      storeInt64(this, offsetInBytes, value);

  @patch
  double _getFloat32(int offsetInBytes) => loadFloat32(this, offsetInBytes);
  @patch
  void _setFloat32(int offsetInBytes, double value) =>
      storeFloat32(this, offsetInBytes, value);

  @patch
  double _getFloat64(int offsetInBytes) => loadFloat64(this, offsetInBytes);
  @patch
  void _setFloat64(int offsetInBytes, double value) =>
      storeFloat64(this, offsetInBytes, value);

  @patch
  int _getUint64(int offsetInBytes) => _getInt64(offsetInBytes);
  @patch
  void _setUint64(int offsetInBytes, int value) =>
      _setInt64(offsetInBytes, value);
}

int _validIndex(int index, int length) {
  if (index < 0 || index >= length) _throwIndexOutside(index, length);
  return index;
}

/// Throws for an [index] that is negative or not below [length].
Never _throwIndexOutside(int index, int length) =>
    throw RangeError.range(index, 0, length - 1, 'length');

int _allocationBytes(int length, int shift) {
  final most = 0x3fffffffffffffff >> shift;
  if (length < 0) throw RangeError.range(length, 0, most, 'length');
  if (length > most) throw const OutOfMemoryError();
  return length << shift;
}
