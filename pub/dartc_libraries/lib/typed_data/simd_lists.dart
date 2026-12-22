part of 'typed_data.dart';

/// The operations of lists of [Float32x4], [Int32x4] and [Float64x2].
base mixin _Lanes<E, L extends TypedDataList<E>> on _Elements<E, L> {
  @override
  List<E> operator +(List<E> other) {
    if (other is! L) return [...this, ...other];
    final count = length + other.length;
    final List<E> sum = _over(Bytes(count * 16), 0, count, count);
    return sum
      ..setRange(0, length, this)
      ..setRange(length, count, other);
  }
}

/// A list of [Float32x4] values.
abstract final class Float32x4List implements TypedDataList<Float32x4> {
  factory(int length) =>
      _Float32x4List(_allocate(length, 16), 0, length, length);

  factory fromList(List<Float32x4> elements) =>
      Float32x4List(elements.length)..setRange(0, elements.length, elements);

  factory view(ByteBuffer buffer, [int offsetInBytes = 0, int? length]) =>
      buffer.asFloat32x4List(offsetInBytes, length);

  factory sublistView(TypedData data, [int start = 0, int? end]) {
    final (offset, length) = _part(data, start, end, 16);
    return _Float32x4List.of(data.buffer, offset, length);
  }

  static const int bytesPerElement = 16;

  Float32x4List asUnmodifiableView();

  @override
  Float32x4List sublist(int start, [int? end]);
}

final class _Float32x4List(
  super._bytes,
  super.offsetInBytes,
  super._length,
  super._writable,
) extends _View
    with
        ListBase<Float32x4>,
        _Elements<Float32x4, Float32x4List>,
        _Lanes<Float32x4, Float32x4List>
    implements Float32x4List {
  new of(ByteBuffer buffer, int offset, int length)
    : this(buffer._bytes, offset, length, buffer._readOnly ? -1 : length);

  @override
  int get elementSizeInBytes => 16;

  @override
  Float32x4 _get(int index) {
    final at = offsetInBytes + index * 16;
    return Float32x4._(
      _bytes.getFloat32(at),
      _bytes.getFloat32(at + 4),
      _bytes.getFloat32(at + 8),
      _bytes.getFloat32(at + 12),
    );
  }

  @override
  void _put(int index, Float32x4 value) {
    final at = offsetInBytes + index * 16;
    _bytes.setFloat32(at, value.x);
    _bytes.setFloat32(at + 4, value.y);
    _bytes.setFloat32(at + 8, value.z);
    _bytes.setFloat32(at + 12, value.w);
  }

  @override
  Float32x4List _over(Bytes bytes, int offset, int length, int writable) =>
      _Float32x4List(bytes, offset, length, writable);

  @override
  bool _sameBytes(Object source) => source is Float32x4List;
}

/// A list of [Int32x4] values.
abstract final class Int32x4List implements TypedDataList<Int32x4> {
  factory(int length) => _Int32x4List(_allocate(length, 16), 0, length, length);

  factory fromList(List<Int32x4> elements) =>
      Int32x4List(elements.length)..setRange(0, elements.length, elements);

  factory view(ByteBuffer buffer, [int offsetInBytes = 0, int? length]) =>
      buffer.asInt32x4List(offsetInBytes, length);

  factory sublistView(TypedData data, [int start = 0, int? end]) {
    final (offset, length) = _part(data, start, end, 16);
    return _Int32x4List.of(data.buffer, offset, length);
  }

  static const int bytesPerElement = 16;

  Int32x4List asUnmodifiableView();

  @override
  Int32x4List sublist(int start, [int? end]);
}

final class _Int32x4List(
  super._bytes,
  super.offsetInBytes,
  super._length,
  super._writable,
) extends _View
    with
        ListBase<Int32x4>,
        _Elements<Int32x4, Int32x4List>,
        _Lanes<Int32x4, Int32x4List>
    implements Int32x4List {
  new of(ByteBuffer buffer, int offset, int length)
    : this(buffer._bytes, offset, length, buffer._readOnly ? -1 : length);

  @override
  int get elementSizeInBytes => 16;

  @override
  Int32x4 _get(int index) {
    final at = offsetInBytes + index * 16;
    return Int32x4._(
      _bytes.getInt32(at),
      _bytes.getInt32(at + 4),
      _bytes.getInt32(at + 8),
      _bytes.getInt32(at + 12),
    );
  }

  @override
  void _put(int index, Int32x4 value) {
    final at = offsetInBytes + index * 16;
    _bytes.set32(at, value.x);
    _bytes.set32(at + 4, value.y);
    _bytes.set32(at + 8, value.z);
    _bytes.set32(at + 12, value.w);
  }

  @override
  Int32x4List _over(Bytes bytes, int offset, int length, int writable) =>
      _Int32x4List(bytes, offset, length, writable);

  @override
  bool _sameBytes(Object source) => source is Int32x4List;
}

/// A list of [Float64x2] values.
abstract final class Float64x2List implements TypedDataList<Float64x2> {
  factory(int length) =>
      _Float64x2List(_allocate(length, 16), 0, length, length);

  factory fromList(List<Float64x2> elements) =>
      Float64x2List(elements.length)..setRange(0, elements.length, elements);

  factory view(ByteBuffer buffer, [int offsetInBytes = 0, int? length]) =>
      buffer.asFloat64x2List(offsetInBytes, length);

  factory sublistView(TypedData data, [int start = 0, int? end]) {
    final (offset, length) = _part(data, start, end, 16);
    return _Float64x2List.of(data.buffer, offset, length);
  }

  static const int bytesPerElement = 16;

  Float64x2List asUnmodifiableView();

  @override
  Float64x2List sublist(int start, [int? end]);
}

final class _Float64x2List(
  super._bytes,
  super.offsetInBytes,
  super._length,
  super._writable,
) extends _View
    with
        ListBase<Float64x2>,
        _Elements<Float64x2, Float64x2List>,
        _Lanes<Float64x2, Float64x2List>
    implements Float64x2List {
  new of(ByteBuffer buffer, int offset, int length)
    : this(buffer._bytes, offset, length, buffer._readOnly ? -1 : length);

  @override
  int get elementSizeInBytes => 16;

  @override
  Float64x2 _get(int index) {
    final at = offsetInBytes + index * 16;
    return Float64x2._(_bytes.getFloat64(at), _bytes.getFloat64(at + 8));
  }

  @override
  void _put(int index, Float64x2 value) {
    final at = offsetInBytes + index * 16;
    _bytes.setFloat64(at, value.x);
    _bytes.setFloat64(at + 8, value.y);
  }

  @override
  Float64x2List _over(Bytes bytes, int offset, int length, int writable) =>
      _Float64x2List(bytes, offset, length, writable);

  @override
  bool _sameBytes(Object source) => source is Float64x2List;
}
