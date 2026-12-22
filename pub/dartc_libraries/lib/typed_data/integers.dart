part of 'typed_data.dart';

abstract final class _TypedIntList() implements TypedDataList<int> {
  @override
  List<int> operator +(List<int> other);
}

/// The operations of integer lists.
base mixin _Integers<L extends TypedDataList<int>> on _Elements<int, L>
    implements _TypedIntList {
  /// Elements of the same type keep it, and any other integers of typed data fit
  /// in 64 bits.
  @override
  List<int> operator +(List<int> other) {
    if (other is! _TypedIntList) return [...this, ...other];
    final count = length + other.length;
    final List<int> sum = other.runtimeType == runtimeType
        ? _over(Bytes(count * elementSizeInBytes), 0, count, count)
        : Int64List(count);
    return sum
      ..setRange(0, length, this)
      ..setRange(length, count, other);
  }

  @override
  void sort([int Function(int a, int b)? compare]) {
    if (_readOnly) _unmodifiable();
    compare == null ? _sortIntegers(this) : super.sort(compare);
  }
}

/// A list of signed 8-bit integers.
abstract final class Int8List implements _TypedIntList {
  factory(int length) => _Int8List(_allocate(length, 1), 0, length, length);

  factory fromList(List<int> elements) =>
      Int8List(elements.length)..setRange(0, elements.length, elements);

  factory view(ByteBuffer buffer, [int offsetInBytes = 0, int? length]) =>
      buffer.asInt8List(offsetInBytes, length);

  factory sublistView(TypedData data, [int start = 0, int? end]) {
    final (offset, length) = _part(data, start, end, 1);
    return _Int8List.of(data.buffer, offset, length);
  }

  static const int bytesPerElement = 1;

  Int8List asUnmodifiableView();

  @override
  Int8List sublist(int start, [int? end]);
}

final class _Int8List(
  super._bytes,
  super.offsetInBytes,
  super._length,
  super._writable,
) extends _View
    with ListBase<int>, _Elements<int, Int8List>, _Integers<Int8List>
    implements Int8List {
  new of(ByteBuffer buffer, int offset, int length)
    : this(buffer._bytes, offset, length, buffer._readOnly ? -1 : length);

  @override
  int get elementSizeInBytes => 1;

  @override
  int _get(int index) => _bytes.getInt8(offsetInBytes + index);

  @override
  void _put(int index, int value) => _bytes.set8(offsetInBytes + index, value);

  @override
  Int8List _over(Bytes bytes, int offset, int length, int writable) =>
      _Int8List(bytes, offset, length, writable);

  @override
  bool _sameBytes(Object source) =>
      source is Int8List || source is Uint8List || source is Uint8ClampedList;
}

/// A list of unsigned 8-bit integers.
abstract final class Uint8List implements _TypedIntList {
  factory(int length) => _Uint8List(_allocate(length, 1), 0, length, length);

  factory fromList(List<int> elements) =>
      Uint8List(elements.length)..setRange(0, elements.length, elements);

  factory view(ByteBuffer buffer, [int offsetInBytes = 0, int? length]) =>
      buffer.asUint8List(offsetInBytes, length);

  factory sublistView(TypedData data, [int start = 0, int? end]) {
    final (offset, length) = _part(data, start, end, 1);
    return _Uint8List.of(data.buffer, offset, length);
  }

  static const int bytesPerElement = 1;

  Uint8List asUnmodifiableView();

  @override
  Uint8List sublist(int start, [int? end]);
}

final class _Uint8List(
  super._bytes,
  super.offsetInBytes,
  super._length,
  super._writable,
) extends _View
    with ListBase<int>, _Elements<int, Uint8List>, _Integers<Uint8List>
    implements Uint8List {
  new of(ByteBuffer buffer, int offset, int length)
    : this(buffer._bytes, offset, length, buffer._readOnly ? -1 : length);

  @override
  int get elementSizeInBytes => 1;

  @override
  int _get(int index) => _bytes.getUint8(offsetInBytes + index);

  @override
  void _put(int index, int value) => _bytes.set8(offsetInBytes + index, value);

  @override
  Uint8List _over(Bytes bytes, int offset, int length, int writable) =>
      _Uint8List(bytes, offset, length, writable);

  @override
  bool _sameBytes(Object source) =>
      source is Uint8List || source is Int8List || source is Uint8ClampedList;
}

/// A list of unsigned 8-bit integers that takes the nearest one for other values.
abstract final class Uint8ClampedList implements _TypedIntList {
  factory(int length) =>
      _Uint8ClampedList(_allocate(length, 1), 0, length, length);

  factory fromList(List<int> elements) =>
      Uint8ClampedList(elements.length)..setRange(0, elements.length, elements);

  factory view(ByteBuffer buffer, [int offsetInBytes = 0, int? length]) =>
      buffer.asUint8ClampedList(offsetInBytes, length);

  factory sublistView(TypedData data, [int start = 0, int? end]) {
    final (offset, length) = _part(data, start, end, 1);
    return _Uint8ClampedList.of(data.buffer, offset, length);
  }

  static const int bytesPerElement = 1;

  Uint8ClampedList asUnmodifiableView();

  @override
  Uint8ClampedList sublist(int start, [int? end]);
}

final class _Uint8ClampedList(
  super._bytes,
  super.offsetInBytes,
  super._length,
  super._writable,
) extends _View
    with
        ListBase<int>,
        _Elements<int, Uint8ClampedList>,
        _Integers<Uint8ClampedList>
    implements Uint8ClampedList {
  new of(ByteBuffer buffer, int offset, int length)
    : this(buffer._bytes, offset, length, buffer._readOnly ? -1 : length);

  @override
  int get elementSizeInBytes => 1;

  @override
  int _get(int index) => _bytes.getUint8(offsetInBytes + index);

  @override
  void _put(int index, int value) => _bytes.set8(
    offsetInBytes + index,
    value < 0 ? 0 : (value > 255 ? 255 : value),
  );

  @override
  Uint8ClampedList _over(Bytes bytes, int offset, int length, int writable) =>
      _Uint8ClampedList(bytes, offset, length, writable);

  @override
  bool _sameBytes(Object source) =>
      source is Uint8ClampedList || source is Uint8List;
}

/// A list of signed 16-bit integers.
abstract final class Int16List implements _TypedIntList {
  factory(int length) => _Int16List(_allocate(length, 2), 0, length, length);

  factory fromList(List<int> elements) =>
      Int16List(elements.length)..setRange(0, elements.length, elements);

  factory view(ByteBuffer buffer, [int offsetInBytes = 0, int? length]) =>
      buffer.asInt16List(offsetInBytes, length);

  factory sublistView(TypedData data, [int start = 0, int? end]) {
    final (offset, length) = _part(data, start, end, 2);
    return _Int16List.of(data.buffer, offset, length);
  }

  static const int bytesPerElement = 2;

  Int16List asUnmodifiableView();

  @override
  Int16List sublist(int start, [int? end]);
}

final class _Int16List(
  super._bytes,
  super.offsetInBytes,
  super._length,
  super._writable,
) extends _View
    with ListBase<int>, _Elements<int, Int16List>, _Integers<Int16List>
    implements Int16List {
  new of(ByteBuffer buffer, int offset, int length)
    : this(buffer._bytes, offset, length, buffer._readOnly ? -1 : length);

  @override
  int get elementSizeInBytes => 2;

  @override
  int _get(int index) => _bytes.getInt16(offsetInBytes + index * 2);

  @override
  void _put(int index, int value) =>
      _bytes.set16(offsetInBytes + index * 2, value);

  @override
  Int16List _over(Bytes bytes, int offset, int length, int writable) =>
      _Int16List(bytes, offset, length, writable);

  @override
  bool _sameBytes(Object source) => source is Int16List || source is Uint16List;
}

/// A list of unsigned 16-bit integers.
abstract final class Uint16List implements _TypedIntList {
  factory(int length) => _Uint16List(_allocate(length, 2), 0, length, length);

  factory fromList(List<int> elements) =>
      Uint16List(elements.length)..setRange(0, elements.length, elements);

  factory view(ByteBuffer buffer, [int offsetInBytes = 0, int? length]) =>
      buffer.asUint16List(offsetInBytes, length);

  factory sublistView(TypedData data, [int start = 0, int? end]) {
    final (offset, length) = _part(data, start, end, 2);
    return _Uint16List.of(data.buffer, offset, length);
  }

  static const int bytesPerElement = 2;

  Uint16List asUnmodifiableView();

  @override
  Uint16List sublist(int start, [int? end]);
}

final class _Uint16List(
  super._bytes,
  super.offsetInBytes,
  super._length,
  super._writable,
) extends _View
    with ListBase<int>, _Elements<int, Uint16List>, _Integers<Uint16List>
    implements Uint16List {
  new of(ByteBuffer buffer, int offset, int length)
    : this(buffer._bytes, offset, length, buffer._readOnly ? -1 : length);

  @override
  int get elementSizeInBytes => 2;

  @override
  int _get(int index) => _bytes.getUint16(offsetInBytes + index * 2);

  @override
  void _put(int index, int value) =>
      _bytes.set16(offsetInBytes + index * 2, value);

  @override
  Uint16List _over(Bytes bytes, int offset, int length, int writable) =>
      _Uint16List(bytes, offset, length, writable);

  @override
  bool _sameBytes(Object source) => source is Uint16List || source is Int16List;
}

/// A list of signed 32-bit integers.
abstract final class Int32List implements _TypedIntList {
  factory(int length) => _Int32List(_allocate(length, 4), 0, length, length);

  factory fromList(List<int> elements) =>
      Int32List(elements.length)..setRange(0, elements.length, elements);

  factory view(ByteBuffer buffer, [int offsetInBytes = 0, int? length]) =>
      buffer.asInt32List(offsetInBytes, length);

  factory sublistView(TypedData data, [int start = 0, int? end]) {
    final (offset, length) = _part(data, start, end, 4);
    return _Int32List.of(data.buffer, offset, length);
  }

  static const int bytesPerElement = 4;

  Int32List asUnmodifiableView();

  @override
  Int32List sublist(int start, [int? end]);
}

final class _Int32List(
  super._bytes,
  super.offsetInBytes,
  super._length,
  super._writable,
) extends _View
    with ListBase<int>, _Elements<int, Int32List>, _Integers<Int32List>
    implements Int32List {
  new of(ByteBuffer buffer, int offset, int length)
    : this(buffer._bytes, offset, length, buffer._readOnly ? -1 : length);

  @override
  int get elementSizeInBytes => 4;

  @override
  int _get(int index) => _bytes.getInt32(offsetInBytes + index * 4);

  @override
  void _put(int index, int value) =>
      _bytes.set32(offsetInBytes + index * 4, value);

  @override
  Int32List _over(Bytes bytes, int offset, int length, int writable) =>
      _Int32List(bytes, offset, length, writable);

  @override
  bool _sameBytes(Object source) => source is Int32List || source is Uint32List;
}

/// A list of unsigned 32-bit integers.
abstract final class Uint32List implements _TypedIntList {
  factory(int length) => _Uint32List(_allocate(length, 4), 0, length, length);

  factory fromList(List<int> elements) =>
      Uint32List(elements.length)..setRange(0, elements.length, elements);

  factory view(ByteBuffer buffer, [int offsetInBytes = 0, int? length]) =>
      buffer.asUint32List(offsetInBytes, length);

  factory sublistView(TypedData data, [int start = 0, int? end]) {
    final (offset, length) = _part(data, start, end, 4);
    return _Uint32List.of(data.buffer, offset, length);
  }

  static const int bytesPerElement = 4;

  Uint32List asUnmodifiableView();

  @override
  Uint32List sublist(int start, [int? end]);
}

final class _Uint32List(
  super._bytes,
  super.offsetInBytes,
  super._length,
  super._writable,
) extends _View
    with ListBase<int>, _Elements<int, Uint32List>, _Integers<Uint32List>
    implements Uint32List {
  new of(ByteBuffer buffer, int offset, int length)
    : this(buffer._bytes, offset, length, buffer._readOnly ? -1 : length);

  @override
  int get elementSizeInBytes => 4;

  @override
  int _get(int index) => _bytes.getUint32(offsetInBytes + index * 4);

  @override
  void _put(int index, int value) =>
      _bytes.set32(offsetInBytes + index * 4, value);

  @override
  Uint32List _over(Bytes bytes, int offset, int length, int writable) =>
      _Uint32List(bytes, offset, length, writable);

  @override
  bool _sameBytes(Object source) => source is Uint32List || source is Int32List;
}

/// A list of 64-bit integers.
abstract final class Int64List implements _TypedIntList {
  factory(int length) => _Int64List(_allocate(length, 8), 0, length, length);

  factory fromList(List<int> elements) =>
      Int64List(elements.length)..setRange(0, elements.length, elements);

  factory view(ByteBuffer buffer, [int offsetInBytes = 0, int? length]) =>
      buffer.asInt64List(offsetInBytes, length);

  factory sublistView(TypedData data, [int start = 0, int? end]) {
    final (offset, length) = _part(data, start, end, 8);
    return _Int64List.of(data.buffer, offset, length);
  }

  static const int bytesPerElement = 8;

  Int64List asUnmodifiableView();

  @override
  Int64List sublist(int start, [int? end]);
}

final class _Int64List(
  super._bytes,
  super.offsetInBytes,
  super._length,
  super._writable,
) extends _View
    with ListBase<int>, _Elements<int, Int64List>, _Integers<Int64List>
    implements Int64List {
  new of(ByteBuffer buffer, int offset, int length)
    : this(buffer._bytes, offset, length, buffer._readOnly ? -1 : length);

  @override
  int get elementSizeInBytes => 8;

  @override
  int _get(int index) => _bytes.getInt64(offsetInBytes + index * 8);

  @override
  void _put(int index, int value) =>
      _bytes.set64(offsetInBytes + index * 8, value);

  @override
  Int64List _over(Bytes bytes, int offset, int length, int writable) =>
      _Int64List(bytes, offset, length, writable);

  @override
  bool _sameBytes(Object source) => source is Int64List || source is Uint64List;
}

/// A list of 64-bit integers. An `int` has 64 bits, so the elements read as in
/// [Int64List].
abstract final class Uint64List implements _TypedIntList {
  factory(int length) => _Uint64List(_allocate(length, 8), 0, length, length);

  factory fromList(List<int> elements) =>
      Uint64List(elements.length)..setRange(0, elements.length, elements);

  factory view(ByteBuffer buffer, [int offsetInBytes = 0, int? length]) =>
      buffer.asUint64List(offsetInBytes, length);

  factory sublistView(TypedData data, [int start = 0, int? end]) {
    final (offset, length) = _part(data, start, end, 8);
    return _Uint64List.of(data.buffer, offset, length);
  }

  static const int bytesPerElement = 8;

  Uint64List asUnmodifiableView();

  @override
  Uint64List sublist(int start, [int? end]);
}

final class _Uint64List(
  super._bytes,
  super.offsetInBytes,
  super._length,
  super._writable,
) extends _View
    with ListBase<int>, _Elements<int, Uint64List>, _Integers<Uint64List>
    implements Uint64List {
  new of(ByteBuffer buffer, int offset, int length)
    : this(buffer._bytes, offset, length, buffer._readOnly ? -1 : length);

  @override
  int get elementSizeInBytes => 8;

  @override
  int _get(int index) => _bytes.getInt64(offsetInBytes + index * 8);

  @override
  void _put(int index, int value) =>
      _bytes.set64(offsetInBytes + index * 8, value);

  @override
  Uint64List _over(Bytes bytes, int offset, int length, int writable) =>
      _Uint64List(bytes, offset, length, writable);

  @override
  bool _sameBytes(Object source) => source is Uint64List || source is Int64List;
}
