// Lists that are somewhere in memory.
import 'dart:_heap/machine.dart'
    show load8, load32, load32Signed, load64, store8, store32, store64;
import 'dart:_heap/objects.dart'
    show load16, loadDouble, loadSingle, store16, storeDouble, storeSingle;

/// Where the bytes of [data] are.
int _dataAddress(Object data) {
  if (data is _TypedListBase) {
    return data._typedData._start + data.offsetInBytes;
  }
  final view = unsafeCast<_ByteDataView>(data);
  return view._typedData._start + view.offsetInBytes;
}

/// Reads and writes elements in memory owned outside the Dart heap.
mixin _ExternalStorage on _TypedList {
  int get _start;
  bool get _isOutside => true;

  int _getInt8(int offsetInBytes) =>
      (load8(_start + offsetInBytes) ^ 0x80) - 0x80;
  void _setInt8(int offsetInBytes, int value) =>
      store8(_start + offsetInBytes, value);
  int _getUint8(int offsetInBytes) => load8(_start + offsetInBytes);
  void _setUint8(int offsetInBytes, int value) =>
      store8(_start + offsetInBytes, value);
  int _getInt16(int offsetInBytes) =>
      (load16(_start + offsetInBytes) ^ 0x8000) - 0x8000;
  void _setInt16(int offsetInBytes, int value) =>
      store16(_start + offsetInBytes, value);
  int _getUint16(int offsetInBytes) => load16(_start + offsetInBytes);
  void _setUint16(int offsetInBytes, int value) =>
      store16(_start + offsetInBytes, value);
  int _getInt32(int offsetInBytes) => load32Signed(_start + offsetInBytes);
  void _setInt32(int offsetInBytes, int value) =>
      store32(_start + offsetInBytes, value);
  int _getUint32(int offsetInBytes) => load32(_start + offsetInBytes);
  void _setUint32(int offsetInBytes, int value) =>
      store32(_start + offsetInBytes, value);
  int _getInt64(int offsetInBytes) => load64(_start + offsetInBytes);
  void _setInt64(int offsetInBytes, int value) =>
      store64(_start + offsetInBytes, value);
  int _getUint64(int offsetInBytes) => load64(_start + offsetInBytes);
  void _setUint64(int offsetInBytes, int value) =>
      store64(_start + offsetInBytes, value);
  double _getFloat32(int offsetInBytes) => loadSingle(_start + offsetInBytes);
  void _setFloat32(int offsetInBytes, double value) =>
      storeSingle(_start + offsetInBytes, value);
  double _getFloat64(int offsetInBytes) => loadDouble(_start + offsetInBytes);
  void _setFloat64(int offsetInBytes, double value) =>
      storeDouble(_start + offsetInBytes, value);
}

Int8List _externalInt8List(int address, int length) =>
    _ExternalInt8Array._(address, length);

@patch
class _ExternalInt8Array with _ExternalStorage {
  final int _start;
  final int length;
  _ExternalInt8Array._(this._start, this.length);

  @patch
  int operator [](int index) {
    _checkRead(index, length);
    return _getInt8(index);
  }
}

Uint8List _externalUint8List(int address, int length) =>
    _ExternalUint8Array._(address, length);

@patch
class _ExternalUint8Array with _ExternalStorage {
  final int _start;
  final int length;
  _ExternalUint8Array._(this._start, this.length);

  @patch
  int operator [](int index) {
    _checkRead(index, length);
    return _getUint8(index);
  }
}

Int16List _externalInt16List(int address, int length) =>
    _ExternalInt16Array._(address, length);

@patch
class _ExternalInt16Array with _ExternalStorage {
  final int _start;
  final int length;
  _ExternalInt16Array._(this._start, this.length);

  @patch
  int operator [](int index) {
    _checkRead(index, length);
    return _getInt16(index << 1);
  }
}

Uint16List _externalUint16List(int address, int length) =>
    _ExternalUint16Array._(address, length);

@patch
class _ExternalUint16Array with _ExternalStorage {
  final int _start;
  final int length;
  _ExternalUint16Array._(this._start, this.length);

  @patch
  int operator [](int index) {
    _checkRead(index, length);
    return _getUint16(index << 1);
  }
}

Int32List _externalInt32List(int address, int length) =>
    _ExternalInt32Array._(address, length);

@patch
class _ExternalInt32Array with _ExternalStorage {
  final int _start;
  final int length;
  _ExternalInt32Array._(this._start, this.length);

  @patch
  int operator [](int index) {
    _checkRead(index, length);
    return _getInt32(index << 2);
  }
}

Uint32List _externalUint32List(int address, int length) =>
    _ExternalUint32Array._(address, length);

@patch
class _ExternalUint32Array with _ExternalStorage {
  final int _start;
  final int length;
  _ExternalUint32Array._(this._start, this.length);

  @patch
  int operator [](int index) {
    _checkRead(index, length);
    return _getUint32(index << 2);
  }
}

Int64List _externalInt64List(int address, int length) =>
    _ExternalInt64Array._(address, length);

@patch
class _ExternalInt64Array with _ExternalStorage {
  final int _start;
  final int length;
  _ExternalInt64Array._(this._start, this.length);

  @patch
  int operator [](int index) {
    _checkRead(index, length);
    return _getInt64(index << 3);
  }
}

Uint64List _externalUint64List(int address, int length) =>
    _ExternalUint64Array._(address, length);

@patch
class _ExternalUint64Array with _ExternalStorage {
  final int _start;
  final int length;
  _ExternalUint64Array._(this._start, this.length);

  @patch
  int operator [](int index) {
    _checkRead(index, length);
    return _getUint64(index << 3);
  }
}

Float32List _externalFloat32List(int address, int length) =>
    _ExternalFloat32Array._(address, length);

@patch
class _ExternalFloat32Array with _ExternalStorage {
  final int _start;
  final int length;
  _ExternalFloat32Array._(this._start, this.length);

  @patch
  double operator [](int index) {
    _checkRead(index, length);
    return _getFloat32(index << 2);
  }
}

Float64List _externalFloat64List(int address, int length) =>
    _ExternalFloat64Array._(address, length);

@patch
class _ExternalFloat64Array with _ExternalStorage {
  final int _start;
  final int length;
  _ExternalFloat64Array._(this._start, this.length);

  @patch
  double operator [](int index) {
    _checkRead(index, length);
    return _getFloat64(index << 3);
  }
}

Uint8ClampedList _externalUint8ClampedList(int address, int length) =>
    _ExternalUint8ClampedArray._(address, length);

@patch
class _ExternalUint8ClampedArray with _ExternalStorage {
  final int _start;
  final int length;
  _ExternalUint8ClampedArray._(this._start, this.length);

  @patch
  int operator [](int index) {
    _checkRead(index, length);
    return _getUint8(index);
  }
}

Int32x4List _externalInt32x4List(int address, int length) =>
    _ExternalInt32x4Array._(address, length);

@patch
class _ExternalInt32x4Array with _ExternalStorage {
  final int _start;
  final int length;
  _ExternalInt32x4Array._(this._start, this.length);

  @patch
  Int32x4 operator [](int index) {
    _checkRead(index, length);
    return _getInt32x4(index << 4);
  }
}

Float32x4List _externalFloat32x4List(int address, int length) =>
    _ExternalFloat32x4Array._(address, length);

@patch
class _ExternalFloat32x4Array with _ExternalStorage {
  final int _start;
  final int length;
  _ExternalFloat32x4Array._(this._start, this.length);

  @patch
  Float32x4 operator [](int index) {
    _checkRead(index, length);
    return _getFloat32x4(index << 4);
  }
}

Float64x2List _externalFloat64x2List(int address, int length) =>
    _ExternalFloat64x2Array._(address, length);

@patch
class _ExternalFloat64x2Array with _ExternalStorage {
  final int _start;
  final int length;
  _ExternalFloat64x2Array._(this._start, this.length);

  @patch
  Float64x2 operator [](int index) {
    _checkRead(index, length);
    return _getFloat64x2(index << 4);
  }
}
