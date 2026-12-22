part of 'ffi.dart';

extension Int8Array on Array<Int8> {
  int operator [](int index) => _bytes.getInt8(_at(index, 1));
  void operator []=(int index, int value) => _bytes.set8(_at(index, 1), value);
  Int8List get elements => bufferOf(_bytes).asInt8List(_offset, _length);
}

extension Int16Array on Array<Int16> {
  int operator [](int index) => _bytes.getInt16(_at(index, 2));
  void operator []=(int index, int value) => _bytes.set16(_at(index, 2), value);
  Int16List get elements => bufferOf(_bytes).asInt16List(_offset, _length);
}

extension Int32Array on Array<Int32> {
  int operator [](int index) => _bytes.getInt32(_at(index, 4));
  void operator []=(int index, int value) => _bytes.set32(_at(index, 4), value);
  Int32List get elements => bufferOf(_bytes).asInt32List(_offset, _length);
}

extension Int64Array on Array<Int64> {
  int operator [](int index) => _bytes.getInt64(_at(index, 8));
  void operator []=(int index, int value) => _bytes.set64(_at(index, 8), value);
  Int64List get elements => bufferOf(_bytes).asInt64List(_offset, _length);
}

extension Uint8Array on Array<Uint8> {
  int operator [](int index) => _bytes.getUint8(_at(index, 1));
  void operator []=(int index, int value) => _bytes.set8(_at(index, 1), value);
  Uint8List get elements => bufferOf(_bytes).asUint8List(_offset, _length);
}

extension Uint16Array on Array<Uint16> {
  int operator [](int index) => _bytes.getUint16(_at(index, 2));
  void operator []=(int index, int value) => _bytes.set16(_at(index, 2), value);
  Uint16List get elements => bufferOf(_bytes).asUint16List(_offset, _length);
}

extension Uint32Array on Array<Uint32> {
  int operator [](int index) => _bytes.getUint32(_at(index, 4));
  void operator []=(int index, int value) => _bytes.set32(_at(index, 4), value);
  Uint32List get elements => bufferOf(_bytes).asUint32List(_offset, _length);
}

extension Uint64Array on Array<Uint64> {
  int operator [](int index) => _bytes.getInt64(_at(index, 8));
  void operator []=(int index, int value) => _bytes.set64(_at(index, 8), value);
  Uint64List get elements => bufferOf(_bytes).asUint64List(_offset, _length);
}

extension FloatArray on Array<Float> {
  double operator [](int index) => _bytes.getFloat32(_at(index, 4));
  void operator []=(int index, double value) =>
      _bytes.setFloat32(_at(index, 4), value);
  Float32List get elements => bufferOf(_bytes).asFloat32List(_offset, _length);
}

extension DoubleArray on Array<Double> {
  double operator [](int index) => _bytes.getFloat64(_at(index, 8));
  void operator []=(int index, double value) =>
      _bytes.setFloat64(_at(index, 8), value);
  Float64List get elements => bufferOf(_bytes).asFloat64List(_offset, _length);
}

extension BoolArray on Array<Bool> {
  bool operator [](int index) => _bytes.getUint8(_at(index, 1)) != 0;
  void operator []=(int index, bool value) =>
      _bytes.set8(_at(index, 1), value ? 1 : 0);
  List<bool> get elements =>
      _ArrayElements(_length, (i) => this[i], (i, value) => this[i] = value);
}
