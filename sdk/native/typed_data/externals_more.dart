// Lists of the other kinds that are somewhere in memory.
import 'dart:_heap/machine.dart'
    show load8, load32, load32Signed, load64, store8, store32, store64;
import 'dart:_heap/objects.dart'
    show load16, loadDouble, loadSingle, store16, storeDouble, storeSingle;

@patch
class _ExternalUint8ClampedArray {
  final int _address;
  final int length;
  _ExternalUint8ClampedArray._(this._address, this.length);

  int get _start => _address;
  bool get _isOutside => true;

  @patch
  int operator [](int index) {
    _checkRead(index, length);
    return _getUint8(index);
  }

  int _getInt8(int offsetInBytes) =>
      (load8(_address + offsetInBytes) ^ 0x80) - 0x80;
  void _setInt8(int offsetInBytes, int value) =>
      store8(_address + offsetInBytes, value);
  int _getUint8(int offsetInBytes) => load8(_address + offsetInBytes);
  void _setUint8(int offsetInBytes, int value) =>
      store8(_address + offsetInBytes, value);
  int _getInt16(int offsetInBytes) =>
      (load16(_address + offsetInBytes) ^ 0x8000) - 0x8000;
  void _setInt16(int offsetInBytes, int value) =>
      store16(_address + offsetInBytes, value);
  int _getUint16(int offsetInBytes) => load16(_address + offsetInBytes);
  void _setUint16(int offsetInBytes, int value) =>
      store16(_address + offsetInBytes, value);
  int _getInt32(int offsetInBytes) => load32Signed(_address + offsetInBytes);
  void _setInt32(int offsetInBytes, int value) =>
      store32(_address + offsetInBytes, value);
  int _getUint32(int offsetInBytes) => load32(_address + offsetInBytes);
  void _setUint32(int offsetInBytes, int value) =>
      store32(_address + offsetInBytes, value);
  int _getInt64(int offsetInBytes) => load64(_address + offsetInBytes);
  void _setInt64(int offsetInBytes, int value) =>
      store64(_address + offsetInBytes, value);
  int _getUint64(int offsetInBytes) => load64(_address + offsetInBytes);
  void _setUint64(int offsetInBytes, int value) =>
      store64(_address + offsetInBytes, value);
  double _getFloat32(int offsetInBytes) => loadSingle(_address + offsetInBytes);
  void _setFloat32(int offsetInBytes, double value) =>
      storeSingle(_address + offsetInBytes, value);
  double _getFloat64(int offsetInBytes) => loadDouble(_address + offsetInBytes);
  void _setFloat64(int offsetInBytes, double value) =>
      storeDouble(_address + offsetInBytes, value);
}

@patch
class _ExternalInt32x4Array {
  final int _address;
  final int length;
  _ExternalInt32x4Array._(this._address, this.length);

  int get _start => _address;
  bool get _isOutside => true;

  @patch
  Int32x4 operator [](int index) {
    _checkRead(index, length);
    return _getInt32x4(index << 4);
  }

  int _getInt8(int offsetInBytes) =>
      (load8(_address + offsetInBytes) ^ 0x80) - 0x80;
  void _setInt8(int offsetInBytes, int value) =>
      store8(_address + offsetInBytes, value);
  int _getUint8(int offsetInBytes) => load8(_address + offsetInBytes);
  void _setUint8(int offsetInBytes, int value) =>
      store8(_address + offsetInBytes, value);
  int _getInt16(int offsetInBytes) =>
      (load16(_address + offsetInBytes) ^ 0x8000) - 0x8000;
  void _setInt16(int offsetInBytes, int value) =>
      store16(_address + offsetInBytes, value);
  int _getUint16(int offsetInBytes) => load16(_address + offsetInBytes);
  void _setUint16(int offsetInBytes, int value) =>
      store16(_address + offsetInBytes, value);
  int _getInt32(int offsetInBytes) => load32Signed(_address + offsetInBytes);
  void _setInt32(int offsetInBytes, int value) =>
      store32(_address + offsetInBytes, value);
  int _getUint32(int offsetInBytes) => load32(_address + offsetInBytes);
  void _setUint32(int offsetInBytes, int value) =>
      store32(_address + offsetInBytes, value);
  int _getInt64(int offsetInBytes) => load64(_address + offsetInBytes);
  void _setInt64(int offsetInBytes, int value) =>
      store64(_address + offsetInBytes, value);
  int _getUint64(int offsetInBytes) => load64(_address + offsetInBytes);
  void _setUint64(int offsetInBytes, int value) =>
      store64(_address + offsetInBytes, value);
  double _getFloat32(int offsetInBytes) => loadSingle(_address + offsetInBytes);
  void _setFloat32(int offsetInBytes, double value) =>
      storeSingle(_address + offsetInBytes, value);
  double _getFloat64(int offsetInBytes) => loadDouble(_address + offsetInBytes);
  void _setFloat64(int offsetInBytes, double value) =>
      storeDouble(_address + offsetInBytes, value);
}

@patch
class _ExternalFloat32x4Array {
  final int _address;
  final int length;
  _ExternalFloat32x4Array._(this._address, this.length);

  int get _start => _address;
  bool get _isOutside => true;

  @patch
  Float32x4 operator [](int index) {
    _checkRead(index, length);
    return _getFloat32x4(index << 4);
  }

  int _getInt8(int offsetInBytes) =>
      (load8(_address + offsetInBytes) ^ 0x80) - 0x80;
  void _setInt8(int offsetInBytes, int value) =>
      store8(_address + offsetInBytes, value);
  int _getUint8(int offsetInBytes) => load8(_address + offsetInBytes);
  void _setUint8(int offsetInBytes, int value) =>
      store8(_address + offsetInBytes, value);
  int _getInt16(int offsetInBytes) =>
      (load16(_address + offsetInBytes) ^ 0x8000) - 0x8000;
  void _setInt16(int offsetInBytes, int value) =>
      store16(_address + offsetInBytes, value);
  int _getUint16(int offsetInBytes) => load16(_address + offsetInBytes);
  void _setUint16(int offsetInBytes, int value) =>
      store16(_address + offsetInBytes, value);
  int _getInt32(int offsetInBytes) => load32Signed(_address + offsetInBytes);
  void _setInt32(int offsetInBytes, int value) =>
      store32(_address + offsetInBytes, value);
  int _getUint32(int offsetInBytes) => load32(_address + offsetInBytes);
  void _setUint32(int offsetInBytes, int value) =>
      store32(_address + offsetInBytes, value);
  int _getInt64(int offsetInBytes) => load64(_address + offsetInBytes);
  void _setInt64(int offsetInBytes, int value) =>
      store64(_address + offsetInBytes, value);
  int _getUint64(int offsetInBytes) => load64(_address + offsetInBytes);
  void _setUint64(int offsetInBytes, int value) =>
      store64(_address + offsetInBytes, value);
  double _getFloat32(int offsetInBytes) => loadSingle(_address + offsetInBytes);
  void _setFloat32(int offsetInBytes, double value) =>
      storeSingle(_address + offsetInBytes, value);
  double _getFloat64(int offsetInBytes) => loadDouble(_address + offsetInBytes);
  void _setFloat64(int offsetInBytes, double value) =>
      storeDouble(_address + offsetInBytes, value);
}

@patch
class _ExternalFloat64x2Array {
  final int _address;
  final int length;
  _ExternalFloat64x2Array._(this._address, this.length);

  int get _start => _address;
  bool get _isOutside => true;

  @patch
  Float64x2 operator [](int index) {
    _checkRead(index, length);
    return _getFloat64x2(index << 4);
  }

  int _getInt8(int offsetInBytes) =>
      (load8(_address + offsetInBytes) ^ 0x80) - 0x80;
  void _setInt8(int offsetInBytes, int value) =>
      store8(_address + offsetInBytes, value);
  int _getUint8(int offsetInBytes) => load8(_address + offsetInBytes);
  void _setUint8(int offsetInBytes, int value) =>
      store8(_address + offsetInBytes, value);
  int _getInt16(int offsetInBytes) =>
      (load16(_address + offsetInBytes) ^ 0x8000) - 0x8000;
  void _setInt16(int offsetInBytes, int value) =>
      store16(_address + offsetInBytes, value);
  int _getUint16(int offsetInBytes) => load16(_address + offsetInBytes);
  void _setUint16(int offsetInBytes, int value) =>
      store16(_address + offsetInBytes, value);
  int _getInt32(int offsetInBytes) => load32Signed(_address + offsetInBytes);
  void _setInt32(int offsetInBytes, int value) =>
      store32(_address + offsetInBytes, value);
  int _getUint32(int offsetInBytes) => load32(_address + offsetInBytes);
  void _setUint32(int offsetInBytes, int value) =>
      store32(_address + offsetInBytes, value);
  int _getInt64(int offsetInBytes) => load64(_address + offsetInBytes);
  void _setInt64(int offsetInBytes, int value) =>
      store64(_address + offsetInBytes, value);
  int _getUint64(int offsetInBytes) => load64(_address + offsetInBytes);
  void _setUint64(int offsetInBytes, int value) =>
      store64(_address + offsetInBytes, value);
  double _getFloat32(int offsetInBytes) => loadSingle(_address + offsetInBytes);
  void _setFloat32(int offsetInBytes, double value) =>
      storeSingle(_address + offsetInBytes, value);
  double _getFloat64(int offsetInBytes) => loadDouble(_address + offsetInBytes);
  void _setFloat64(int offsetInBytes, double value) =>
      storeDouble(_address + offsetInBytes, value);
}
