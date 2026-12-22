part of 'typed_data.dart';

abstract final class _TypedFloatList() implements TypedDataList<double> {
  @override
  List<double> operator +(List<double> other);
}

/// The operations of floating-point lists.
base mixin _Floats<L extends TypedDataList<double>> on _Elements<double, L>
    implements _TypedFloatList {
  @override
  List<double> operator +(List<double> other) {
    if (other is! _TypedFloatList) return [...this, ...other];
    final count = length + other.length;
    final List<double> sum = other.runtimeType == runtimeType
        ? _over(Bytes(count * elementSizeInBytes), 0, count, count)
        : Float64List(count);
    return sum
      ..setRange(0, length, this)
      ..setRange(length, count, other);
  }
}

/// A list of 32-bit floating-point numbers.
abstract final class Float32List implements _TypedFloatList {
  factory(int length) => _Float32List(_allocate(length, 4), 0, length, length);

  factory fromList(List<double> elements) =>
      Float32List(elements.length)..setRange(0, elements.length, elements);

  factory view(ByteBuffer buffer, [int offsetInBytes = 0, int? length]) =>
      buffer.asFloat32List(offsetInBytes, length);

  factory sublistView(TypedData data, [int start = 0, int? end]) {
    final (offset, length) = _part(data, start, end, 4);
    return _Float32List.of(data.buffer, offset, length);
  }

  static const int bytesPerElement = 4;

  Float32List asUnmodifiableView();

  @override
  Float32List sublist(int start, [int? end]);
}

final class _Float32List(
  super._bytes,
  super.offsetInBytes,
  super._length,
  super._writable,
) extends _View
    with ListBase<double>, _Elements<double, Float32List>, _Floats<Float32List>
    implements Float32List {
  new of(ByteBuffer buffer, int offset, int length)
    : this(buffer._bytes, offset, length, buffer._readOnly ? -1 : length);

  @override
  int get elementSizeInBytes => 4;

  @override
  double _get(int index) => _bytes.getFloat32(offsetInBytes + index * 4);

  @override
  void _put(int index, double value) =>
      _bytes.setFloat32(offsetInBytes + index * 4, value);

  @override
  Float32List _over(Bytes bytes, int offset, int length, int writable) =>
      _Float32List(bytes, offset, length, writable);

  @override
  bool _sameBytes(Object source) => source is Float32List;
}

/// A list of 64-bit floating-point numbers.
abstract final class Float64List implements _TypedFloatList {
  factory(int length) => _Float64List(_allocate(length, 8), 0, length, length);

  factory fromList(List<double> elements) =>
      Float64List(elements.length)..setRange(0, elements.length, elements);

  factory view(ByteBuffer buffer, [int offsetInBytes = 0, int? length]) =>
      buffer.asFloat64List(offsetInBytes, length);

  factory sublistView(TypedData data, [int start = 0, int? end]) {
    final (offset, length) = _part(data, start, end, 8);
    return _Float64List.of(data.buffer, offset, length);
  }

  static const int bytesPerElement = 8;

  Float64List asUnmodifiableView();

  @override
  Float64List sublist(int start, [int? end]);
}

final class _Float64List(
  super._bytes,
  super.offsetInBytes,
  super._length,
  super._writable,
) extends _View
    with ListBase<double>, _Elements<double, Float64List>, _Floats<Float64List>
    implements Float64List {
  new of(ByteBuffer buffer, int offset, int length)
    : this(buffer._bytes, offset, length, buffer._readOnly ? -1 : length);

  @override
  int get elementSizeInBytes => 8;

  @override
  double _get(int index) => _bytes.getFloat64(offsetInBytes + index * 8);

  @override
  void _put(int index, double value) =>
      _bytes.setFloat64(offsetInBytes + index * 8, value);

  @override
  Float64List _over(Bytes bytes, int offset, int length, int writable) =>
      _Float64List(bytes, offset, length, writable);

  @override
  bool _sameBytes(Object source) => source is Float64List;
}
