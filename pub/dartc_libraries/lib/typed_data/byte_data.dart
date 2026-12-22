part of 'typed_data.dart';

/// The order of the bytes of a number.
final class const Endian._(final bool _littleEndian) {
  static const Endian big = Endian._(false);
  static const Endian little = Endian._(true);

  /// Every target of dartc is little endian.
  static final Endian host = little;
}

/// Bytes read and written as numbers of any size, order and alignment.
final class ByteData._(
  super._bytes,
  super.offsetInBytes,
  super._length,
  super._writable,
) extends _View {
  factory(int length) => ByteData._(_allocate(length, 1), 0, length, length);

  factory view(ByteBuffer buffer, [int offsetInBytes = 0, int? length]) =>
      buffer.asByteData(offsetInBytes, length);

  factory sublistView(TypedData data, [int start = 0, int? end]) {
    final (offset, length) = _part(data, start, end, 1);
    return ByteData._of(data.buffer, offset, length);
  }

  new _of(ByteBuffer buffer, int offset, int length)
    : this._(buffer._bytes, offset, length, buffer._readOnly ? -1 : length);

  @override
  int get elementSizeInBytes => 1;

  ByteData asUnmodifiableView() =>
      ByteData._(_bytes, offsetInBytes, _length, -1);

  /// The place in memory of the [size] bytes at [offset].
  int _read(int offset, int size) {
    if (offset < 0 || offset > _length - size) _outside(offset, size);
    return offsetInBytes + offset;
  }

  int _write(int offset, int size) {
    if (offset < 0 || offset > _writable - size) {
      if (_readOnly) _unmodifiable();
      _outside(offset, size);
    }
    return offsetInBytes + offset;
  }

  Never _outside(int offset, int size) =>
      throw RangeError.range(offset, 0, _length - size, 'byteOffset');

  int getInt8(int byteOffset) => _bytes.getInt8(_read(byteOffset, 1));

  void setInt8(int byteOffset, int value) =>
      _bytes.set8(_write(byteOffset, 1), value);

  int getUint8(int byteOffset) => _bytes.getUint8(_read(byteOffset, 1));

  void setUint8(int byteOffset, int value) =>
      _bytes.set8(_write(byteOffset, 1), value);

  int getInt16(int byteOffset, [Endian endian = Endian.big]) {
    final value = _bytes.getInt16(_read(byteOffset, 2));
    return endian._littleEndian ? value : _swap16(value).toSigned(16);
  }

  void setInt16(int byteOffset, int value, [Endian endian = Endian.big]) =>
      _bytes.set16(
        _write(byteOffset, 2),
        endian._littleEndian ? value : _swap16(value),
      );

  int getUint16(int byteOffset, [Endian endian = Endian.big]) {
    final value = _bytes.getUint16(_read(byteOffset, 2));
    return endian._littleEndian ? value : _swap16(value);
  }

  void setUint16(int byteOffset, int value, [Endian endian = Endian.big]) =>
      _bytes.set16(
        _write(byteOffset, 2),
        endian._littleEndian ? value : _swap16(value),
      );

  int getInt32(int byteOffset, [Endian endian = Endian.big]) {
    final value = _bytes.getInt32(_read(byteOffset, 4));
    return endian._littleEndian ? value : _swap32(value).toSigned(32);
  }

  void setInt32(int byteOffset, int value, [Endian endian = Endian.big]) =>
      _bytes.set32(
        _write(byteOffset, 4),
        endian._littleEndian ? value : _swap32(value),
      );

  int getUint32(int byteOffset, [Endian endian = Endian.big]) {
    final value = _bytes.getUint32(_read(byteOffset, 4));
    return endian._littleEndian ? value : _swap32(value);
  }

  void setUint32(int byteOffset, int value, [Endian endian = Endian.big]) =>
      _bytes.set32(
        _write(byteOffset, 4),
        endian._littleEndian ? value : _swap32(value),
      );

  int getInt64(int byteOffset, [Endian endian = Endian.big]) {
    final value = _bytes.getInt64(_read(byteOffset, 8));
    return endian._littleEndian ? value : _swap64(value);
  }

  void setInt64(int byteOffset, int value, [Endian endian = Endian.big]) =>
      _bytes.set64(
        _write(byteOffset, 8),
        endian._littleEndian ? value : _swap64(value),
      );

  int getUint64(int byteOffset, [Endian endian = Endian.big]) {
    final value = _bytes.getInt64(_read(byteOffset, 8));
    return endian._littleEndian ? value : _swap64(value);
  }

  void setUint64(int byteOffset, int value, [Endian endian = Endian.big]) =>
      _bytes.set64(
        _write(byteOffset, 8),
        endian._littleEndian ? value : _swap64(value),
      );

  double getFloat32(int byteOffset, [Endian endian = Endian.big]) {
    final at = _read(byteOffset, 4);
    return endian._littleEndian
        ? _bytes.getFloat32(at)
        : singleFromBits(_swap32(_bytes.getInt32(at)));
  }

  void setFloat32(int byteOffset, double value, [Endian endian = Endian.big]) {
    final at = _write(byteOffset, 4);
    endian._littleEndian
        ? _bytes.setFloat32(at, value)
        : _bytes.set32(at, _swap32(singleBits(value)));
  }

  double getFloat64(int byteOffset, [Endian endian = Endian.big]) {
    final at = _read(byteOffset, 8);
    return endian._littleEndian
        ? _bytes.getFloat64(at)
        : doubleFromBits(_swap64(_bytes.getInt64(at)));
  }

  void setFloat64(int byteOffset, double value, [Endian endian = Endian.big]) {
    final at = _write(byteOffset, 8);
    endian._littleEndian
        ? _bytes.setFloat64(at, value)
        : _bytes.set64(at, _swap64(doubleBits(value)));
  }
}

/// The low two bytes of [value] in the other order.
int _swap16(int value) => (value & 0xff) << 8 | (value >> 8) & 0xff;

int _swap32(int value) => _swap16(value) << 16 | _swap16(value >> 16);

int _swap64(int value) => _swap32(value) << 32 | _swap32(value >> 32);
