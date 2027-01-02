part of 'views.dart';

/// The bytes that typed data objects share.
final class ByteBuffer._(final Bytes _bytes, final bool _readOnly) {
  int get lengthInBytes => _bytes.length;

  /// The bytes of a view from [offset] on.
  Bytes _from(int offset) => _bytes.from(offset);

  /// What such a view says of its start.
  int _startOf(int offset) => _readOnly ? ~offset : offset;

  Uint8List asUint8List([int offsetInBytes = 0, int? length]) =>
      _Uint8List.of(this, offsetInBytes, _elements(offsetInBytes, length, 1));

  Int8List asInt8List([int offsetInBytes = 0, int? length]) =>
      _Int8List.of(this, offsetInBytes, _elements(offsetInBytes, length, 1));

  Uint8ClampedList asUint8ClampedList([int offsetInBytes = 0, int? length]) =>
      _Uint8ClampedList.of(
        this,
        offsetInBytes,
        _elements(offsetInBytes, length, 1),
      );

  Uint16List asUint16List([int offsetInBytes = 0, int? length]) =>
      _Uint16List.of(this, offsetInBytes, _elements(offsetInBytes, length, 2));

  Int16List asInt16List([int offsetInBytes = 0, int? length]) =>
      _Int16List.of(this, offsetInBytes, _elements(offsetInBytes, length, 2));

  Uint32List asUint32List([int offsetInBytes = 0, int? length]) =>
      _Uint32List.of(this, offsetInBytes, _elements(offsetInBytes, length, 4));

  Int32List asInt32List([int offsetInBytes = 0, int? length]) =>
      _Int32List.of(this, offsetInBytes, _elements(offsetInBytes, length, 4));

  Uint64List asUint64List([int offsetInBytes = 0, int? length]) =>
      _Uint64List.of(this, offsetInBytes, _elements(offsetInBytes, length, 8));

  Int64List asInt64List([int offsetInBytes = 0, int? length]) =>
      _Int64List.of(this, offsetInBytes, _elements(offsetInBytes, length, 8));

  Int32x4List asInt32x4List([int offsetInBytes = 0, int? length]) =>
      _Int32x4List.of(
        this,
        offsetInBytes,
        _elements(offsetInBytes, length, 16),
      );

  Float32List asFloat32List([int offsetInBytes = 0, int? length]) =>
      _Float32List.of(this, offsetInBytes, _elements(offsetInBytes, length, 4));

  Float64List asFloat64List([int offsetInBytes = 0, int? length]) =>
      _Float64List.of(this, offsetInBytes, _elements(offsetInBytes, length, 8));

  Float32x4List asFloat32x4List([int offsetInBytes = 0, int? length]) =>
      _Float32x4List.of(
        this,
        offsetInBytes,
        _elements(offsetInBytes, length, 16),
      );

  Float64x2List asFloat64x2List([int offsetInBytes = 0, int? length]) =>
      _Float64x2List.of(
        this,
        offsetInBytes,
        _elements(offsetInBytes, length, 16),
      );

  ByteData asByteData([int offsetInBytes = 0, int? length]) =>
      ByteData._of(this, offsetInBytes, _elements(offsetInBytes, length, 1));

  /// Two buffers over the same bytes are equal, because views create theirs
  /// when asked.
  @override
  bool operator ==(Object other) =>
      other is ByteBuffer &&
      addressIn(_bytes) == addressIn(other._bytes) &&
      lengthInBytes == other.lengthInBytes;

  @override
  int get hashCode => addressIn(_bytes);

  /// How many elements of [size] bytes a view from [offset] holds: [length],
  /// or as many as fit.
  int _elements(int offset, int? length, int size) {
    final bytes = lengthInBytes;
    if (offset < 0 || offset > bytes) {
      throw RangeError.range(offset, 0, bytes, 'offsetInBytes');
    }
    if (offset % size != 0) {
      throw ArgumentError.value(
        offset,
        'offsetInBytes',
        'must be a multiple of $size',
      );
    }
    final most = (bytes - offset) ~/ size;
    if (length == null) return most;
    if (length < 0 || length > most) {
      throw RangeError.range(length, 0, most, 'length');
    }
    return length;
  }
}

/// A view of bytes in a [ByteBuffer].
abstract final class TypedData() {
  int get elementSizeInBytes;
  int get offsetInBytes;
  int get lengthInBytes;
  ByteBuffer get buffer;
}

/// The bytes from [offsetInBytes] on that hold [_length] elements. [_bytes]
/// begins with the first of these, so that an access adds only its index.
///
/// All bits of its offset are inverted in the [_start] of a read-only view. Such
/// a view has no [_writable] elements, so that a write compares its index once,
/// as a read does.
abstract base class _View(
  final Bytes _bytes,
  final int _start,
  final int _length,
) implements TypedData {
  final int _writable = _start < 0 ? 0 : _length;

  @override
  int get offsetInBytes => _start < 0 ? ~_start : _start;

  @override
  int get lengthInBytes => _length * elementSizeInBytes;

  bool get _readOnly => _start < 0;

  @override
  ByteBuffer get buffer => ByteBuffer._(_bytes.from(-offsetInBytes), _readOnly);
}

/// New zeroed memory for [length] elements of [size] bytes.
Bytes _allocate(int length, int size) {
  const most = 0x7ffffffffffff;
  if (length < 0 || length > most) {
    throw RangeError.range(length, 0, most, 'length');
  }
  return Bytes(length * size);
}

/// How many elements [data] has.
int _lengthOf(TypedData data) => data.lengthInBytes ~/ data.elementSizeInBytes;

/// The offset in the buffer of [data] of its element [start], and how many
/// elements of [size] bytes follow until [end].
(int, int) _part(TypedData data, int start, int end, int size) {
  final from = data.elementSizeInBytes;
  final last = RangeError.checkValidRange(
    start,
    end,
    data.lengthInBytes ~/ from,
  );
  final offset = data.offsetInBytes + start * from;
  final bytes = (last - start) * from;
  if (bytes % size != 0 || offset % size != 0) {
    throw ArgumentError('The range is not aligned to $size bytes');
  }
  return (offset, bytes ~/ size);
}

Never _badIndex(int index, _View view) =>
    throw IndexError.withLength(index, view._length, indexable: view);

/// The failure of a write at [index] of a view that cannot take it.
Never _badWrite(int index, _View view) {
  if (view._readOnly) _unmodifiable();
  _badIndex(index, view);
}

Never _unmodifiable() =>
    throw UnsupportedError('Cannot modify an unmodifiable view');

Never _fixedLength() =>
    throw UnsupportedError('Cannot change the length of a fixed-length list');
