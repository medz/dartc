import 'dart:_heap/objects.dart'
    show
        lengthOf,
        loadInt8,
        loadUint8,
        loadInt16,
        loadUint16,
        loadInt32,
        loadUint32,
        loadInt64,
        loadFloat32,
        loadFloat64,
        newArray;

@patch
class Int8List {
  @patch
  factory Int8List(int length) =>
      newArray<_Int8List>(_allocationBytes(length, 0));
}

@patch
@pragma('dartc:elements', 'bytes')
class _Int8List {
  int get length => lengthOf(this);

  @patch
  int operator [](int index) =>
      loadInt8(this, _validIndex(index, lengthOf(this)));
}

@patch
class _Int8ArrayView {
  @patch
  _Int8ArrayView._(super.data, super.offset, super.length) : super._view();

  @patch
  int operator [](int index) =>
      _typedData._getInt8(offsetInBytes + _validIndex(index, length));
}

@patch
class _UnmodifiableInt8ArrayView {
  @patch
  _UnmodifiableInt8ArrayView._(super.data, super.offset, super.length)
    : super._();
}

@patch
class Uint8List {
  @patch
  factory Uint8List(int length) =>
      newArray<_Uint8List>(_allocationBytes(length, 0));
}

@patch
@pragma('dartc:elements', 'bytes')
class _Uint8List {
  int get length => lengthOf(this);

  @patch
  int operator [](int index) =>
      loadUint8(this, _validIndex(index, lengthOf(this)));
}

@patch
class _Uint8ArrayView {
  @patch
  _Uint8ArrayView._(super.data, super.offset, super.length) : super._view();

  @patch
  int operator [](int index) =>
      _typedData._getUint8(offsetInBytes + _validIndex(index, length));
}

@patch
class _UnmodifiableUint8ArrayView {
  @patch
  _UnmodifiableUint8ArrayView._(super.data, super.offset, super.length)
    : super._();
}

@patch
class Uint8ClampedList {
  @patch
  factory Uint8ClampedList(int length) =>
      newArray<_Uint8ClampedList>(_allocationBytes(length, 0));
}

@patch
@pragma('dartc:elements', 'bytes')
class _Uint8ClampedList {
  int get length => lengthOf(this);

  @patch
  int operator [](int index) =>
      loadUint8(this, _validIndex(index, lengthOf(this)));
}

@patch
class _Uint8ClampedArrayView {
  @patch
  _Uint8ClampedArrayView._(super.data, super.offset, super.length)
    : super._view();

  @patch
  int operator [](int index) =>
      _typedData._getUint8(offsetInBytes + _validIndex(index, length));
}

@patch
class _UnmodifiableUint8ClampedArrayView {
  @patch
  _UnmodifiableUint8ClampedArrayView._(super.data, super.offset, super.length)
    : super._();
}

@patch
class Int16List {
  @patch
  factory Int16List(int length) =>
      newArray<_Int16List>(_allocationBytes(length, 1));
}

@patch
@pragma('dartc:elements', 'bytes')
class _Int16List {
  int get length => lengthOf(this) >> 1;

  @patch
  int operator [](int index) =>
      loadInt16(this, _validIndex(index, lengthOf(this) >> 1) << 1);
}

@patch
class _Int16ArrayView {
  @patch
  _Int16ArrayView._(super.data, super.offset, super.length) : super._view();

  @patch
  int operator [](int index) =>
      _typedData._getInt16(offsetInBytes + (_validIndex(index, length) << 1));
}

@patch
class _UnmodifiableInt16ArrayView {
  @patch
  _UnmodifiableInt16ArrayView._(super.data, super.offset, super.length)
    : super._();
}

@patch
class Uint16List {
  @patch
  factory Uint16List(int length) =>
      newArray<_Uint16List>(_allocationBytes(length, 1));
}

@patch
@pragma('dartc:elements', 'bytes')
class _Uint16List {
  int get length => lengthOf(this) >> 1;

  @patch
  int operator [](int index) =>
      loadUint16(this, _validIndex(index, lengthOf(this) >> 1) << 1);
}

@patch
class _Uint16ArrayView {
  @patch
  _Uint16ArrayView._(super.data, super.offset, super.length) : super._view();

  @patch
  int operator [](int index) =>
      _typedData._getUint16(offsetInBytes + (_validIndex(index, length) << 1));
}

@patch
class _UnmodifiableUint16ArrayView {
  @patch
  _UnmodifiableUint16ArrayView._(super.data, super.offset, super.length)
    : super._();
}

@patch
class Int32List {
  @patch
  factory Int32List(int length) =>
      newArray<_Int32List>(_allocationBytes(length, 2));
}

@patch
@pragma('dartc:elements', 'bytes')
class _Int32List {
  int get length => lengthOf(this) >> 2;

  @patch
  int operator [](int index) =>
      loadInt32(this, _validIndex(index, lengthOf(this) >> 2) << 2);
}

@patch
class _Int32ArrayView {
  @patch
  _Int32ArrayView._(super.data, super.offset, super.length) : super._view();

  @patch
  int operator [](int index) =>
      _typedData._getInt32(offsetInBytes + (_validIndex(index, length) << 2));
}

@patch
class _UnmodifiableInt32ArrayView {
  @patch
  _UnmodifiableInt32ArrayView._(super.data, super.offset, super.length)
    : super._();
}

@patch
class Uint32List {
  @patch
  factory Uint32List(int length) =>
      newArray<_Uint32List>(_allocationBytes(length, 2));
}

@patch
@pragma('dartc:elements', 'bytes')
class _Uint32List {
  int get length => lengthOf(this) >> 2;

  @patch
  int operator [](int index) =>
      loadUint32(this, _validIndex(index, lengthOf(this) >> 2) << 2);
}

@patch
class _Uint32ArrayView {
  @patch
  _Uint32ArrayView._(super.data, super.offset, super.length) : super._view();

  @patch
  int operator [](int index) =>
      _typedData._getUint32(offsetInBytes + (_validIndex(index, length) << 2));
}

@patch
class _UnmodifiableUint32ArrayView {
  @patch
  _UnmodifiableUint32ArrayView._(super.data, super.offset, super.length)
    : super._();
}

@patch
class Int64List {
  @patch
  factory Int64List(int length) =>
      newArray<_Int64List>(_allocationBytes(length, 3));
}

@patch
@pragma('dartc:elements', 'bytes')
class _Int64List {
  int get length => lengthOf(this) >> 3;

  @patch
  int operator [](int index) =>
      loadInt64(this, _validIndex(index, lengthOf(this) >> 3) << 3);
}

@patch
class _Int64ArrayView {
  @patch
  _Int64ArrayView._(super.data, super.offset, super.length) : super._view();

  @patch
  int operator [](int index) =>
      _typedData._getInt64(offsetInBytes + (_validIndex(index, length) << 3));
}

@patch
class _UnmodifiableInt64ArrayView {
  @patch
  _UnmodifiableInt64ArrayView._(super.data, super.offset, super.length)
    : super._();
}

@patch
class Uint64List {
  @patch
  factory Uint64List(int length) =>
      newArray<_Uint64List>(_allocationBytes(length, 3));
}

@patch
@pragma('dartc:elements', 'bytes')
class _Uint64List {
  int get length => lengthOf(this) >> 3;

  @patch
  int operator [](int index) =>
      loadInt64(this, _validIndex(index, lengthOf(this) >> 3) << 3);
}

@patch
class _Uint64ArrayView {
  @patch
  _Uint64ArrayView._(super.data, super.offset, super.length) : super._view();

  @patch
  int operator [](int index) =>
      _typedData._getInt64(offsetInBytes + (_validIndex(index, length) << 3));
}

@patch
class _UnmodifiableUint64ArrayView {
  @patch
  _UnmodifiableUint64ArrayView._(super.data, super.offset, super.length)
    : super._();
}

@patch
class Float32List {
  @patch
  factory Float32List(int length) =>
      newArray<_Float32List>(_allocationBytes(length, 2));
}

@patch
@pragma('dartc:elements', 'bytes')
class _Float32List {
  int get length => lengthOf(this) >> 2;

  @patch
  double operator [](int index) =>
      loadFloat32(this, _validIndex(index, lengthOf(this) >> 2) << 2);
}

@patch
class _Float32ArrayView {
  @patch
  _Float32ArrayView._(super.data, super.offset, super.length) : super._view();

  @patch
  double operator [](int index) =>
      _typedData._getFloat32(offsetInBytes + (_validIndex(index, length) << 2));
}

@patch
class _UnmodifiableFloat32ArrayView {
  @patch
  _UnmodifiableFloat32ArrayView._(super.data, super.offset, super.length)
    : super._();
}

@patch
class Float64List {
  @patch
  factory Float64List(int length) =>
      newArray<_Float64List>(_allocationBytes(length, 3));
}

@patch
@pragma('dartc:elements', 'bytes')
class _Float64List {
  int get length => lengthOf(this) >> 3;

  @patch
  double operator [](int index) =>
      loadFloat64(this, _validIndex(index, lengthOf(this) >> 3) << 3);
}

@patch
class _Float64ArrayView {
  @patch
  _Float64ArrayView._(super.data, super.offset, super.length) : super._view();

  @patch
  double operator [](int index) =>
      _typedData._getFloat64(offsetInBytes + (_validIndex(index, length) << 3));
}

@patch
class _UnmodifiableFloat64ArrayView {
  @patch
  _UnmodifiableFloat64ArrayView._(super.data, super.offset, super.length)
    : super._();
}

@patch
class _TypedListView {
  @patch
  final _TypedList _typedData;
  @patch
  final int offsetInBytes;
  final int length;

  _TypedListView._view(this._typedData, this.offsetInBytes, this.length);
}

@patch
class _ByteDataView {
  @patch
  final _TypedList _typedData;
  @patch
  final int offsetInBytes;
  @patch
  final int length;

  @patch
  _ByteDataView._(this._typedData, this.offsetInBytes, this.length);
}

@patch
class _UnmodifiableByteDataView {
  @patch
  _UnmodifiableByteDataView._(super.data, super.offset, super.length)
    : super._();
}

@patch
class _TypedIntListViewBase {
  _TypedIntListViewBase._view(super.data, super.offset, super.length)
    : super._view();
}

@patch
class _TypedDoubleListViewBase {
  _TypedDoubleListViewBase._view(super.data, super.offset, super.length)
    : super._view();
}

@patch
class _TypedFloat32x4ListViewBase {
  _TypedFloat32x4ListViewBase._view(super.data, super.offset, super.length)
    : super._view();
}

@patch
class _TypedInt32x4ListViewBase {
  _TypedInt32x4ListViewBase._view(super.data, super.offset, super.length)
    : super._view();
}

@patch
class _TypedFloat64x2ListViewBase {
  _TypedFloat64x2ListViewBase._view(super.data, super.offset, super.length)
    : super._view();
}
