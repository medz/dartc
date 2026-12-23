part of 'internal.dart';

/// The kinds of `Dart_CObject`. An object of C has its kind in the first word
/// and what belongs to it from the second on.
abstract final class _CKind() {
  static const none = 0;
  static const boolean = 1;
  static const int32 = 2;
  static const int64 = 3;
  static const double = 4;
  static const string = 5;
  static const array = 6;
  static const typedData = 7;
  static const externalTypedData = 8;
  static const sendPort = 9;
  static const capability = 10;
  static const nativePointer = 11;
  static const unsupported = 12;
  static const unmodifiableExternalTypedData = 13;

  static const bytes = 48;
}

/// The kinds of `Dart_TypedData_Type` in their order.
enum _NumberKind(final int bytes) {
  byteData(1),
  int8(1),
  uint8(1),
  uint8Clamped(1),
  int16(2),
  uint16(2),
  int32(4),
  uint32(4),
  int64(8),
  uint64(8),
  float32(4),
  float64(8),
  int32x4(16),
  float32x4(16),
  float64x2(16);

  static _NumberKind of(TypedData data) => switch (data) {
    ByteData() => byteData,
    Int8List() => int8,
    Uint8List() => uint8,
    Uint8ClampedList() => uint8Clamped,
    Int16List() => int16,
    Uint16List() => uint16,
    Int32List() => int32,
    Uint32List() => uint32,
    Int64List() => int64,
    Uint64List() => uint64,
    Float32List() => float32,
    Float64List() => float64,
    Int32x4List() => int32x4,
    Float32x4List() => float32x4,
    _ => float64x2,
  };

  TypedData on(ByteBuffer buffer) => switch (this) {
    byteData => buffer.asByteData(),
    int8 => buffer.asInt8List(),
    uint8 => buffer.asUint8List(),
    uint8Clamped => buffer.asUint8ClampedList(),
    int16 => buffer.asInt16List(),
    uint16 => buffer.asUint16List(),
    int32 => buffer.asInt32List(),
    uint32 => buffer.asUint32List(),
    int64 => buffer.asInt64List(),
    uint64 => buffer.asUint64List(),
    float32 => buffer.asFloat32List(),
    float64 => buffer.asFloat64List(),
    int32x4 => buffer.asInt32x4List(),
    float32x4 => buffer.asFloat32x4List(),
    float64x2 => buffer.asFloat64x2List(),
  };

  static TypedData unmodifiable(TypedData data) => switch (data) {
    ByteData() => data.asUnmodifiableView(),
    Int8List() => data.asUnmodifiableView(),
    Uint8List() => data.asUnmodifiableView(),
    Uint8ClampedList() => data.asUnmodifiableView(),
    Int16List() => data.asUnmodifiableView(),
    Uint16List() => data.asUnmodifiableView(),
    Int32List() => data.asUnmodifiableView(),
    Uint32List() => data.asUnmodifiableView(),
    Int64List() => data.asUnmodifiableView(),
    Uint64List() => data.asUnmodifiableView(),
    Float32List() => data.asUnmodifiableView(),
    Float64List() => data.asUnmodifiableView(),
    Int32x4List() => data.asUnmodifiableView(),
    Float32x4List() => data.asUnmodifiableView(),
    Float64x2List() => data.asUnmodifiableView(),
    _ => data,
  };
}

/// Memory that C reads, and what there was before it.
// ignore: unused_field_from_primary_constructor
final class _Piece(final Bytes _bytes, final _Piece? _next);

/// Makes the objects of C for a value, which live until [free].
final class _CWriter() {
  _Piece? _memory;

  /// A list can contain itself.
  final _lists = Map<Object, int>.identity();

  void free() => _memory = null;

  Bytes _allocate(int length) {
    final bytes = Bytes(length);
    _memory = _Piece(bytes, _memory);
    return bytes;
  }

  /// Gives the address of the object for [value].
  int write(Object? value) {
    if (_lists[value] case final known?) return known;
    final object = _allocate(_CKind.bytes);
    int made(int kind) {
      object.set64(0, kind);
      return addressOf(object);
    }

    switch (value) {
      case null:
        return made(_CKind.none);
      case final bool value:
        object.set64(8, value ? 1 : 0);
        return made(_CKind.boolean);
      case final int value:
        object.set64(8, value);
        return made(value == value.toSigned(32) ? _CKind.int32 : _CKind.int64);
      case final double value:
        object.set64(8, doubleBits(value));
        return made(_CKind.double);
      case final String value:
        final text = utf8.encode(value);
        // A zero ends it.
        final bytes = _allocate(text.length + 1);
        for (final (i, byte) in text.indexed) {
          bytes.set8(i, byte);
        }
        object.set64(8, addressOf(bytes));
        return made(_CKind.string);
      case final TypedData value:
        final kind = _NumberKind.of(value);
        final bytes = _allocate(value.lengthInBytes)
          ..copy(
            0,
            bytesOf(value.buffer),
            value.offsetInBytes,
            value.lengthInBytes,
          );
        object
          ..set64(8, kind.index)
          ..set64(16, value.lengthInBytes ~/ kind.bytes)
          ..set64(24, addressOf(bytes));
        return made(_CKind.typedData);
      case final List<Object?> value:
        final address = _lists[value] = made(_CKind.array);
        final places = _allocate(8 * value.length);
        object
          ..set64(8, value.length)
          ..set64(16, addressOf(places));
        for (final (i, element) in value.indexed) {
          places.set64(8 * i, write(element));
        }
        return address;
      case final _SendPort value:
        final port = nativePortOf(value);
        object
          ..set64(8, port)
          ..set64(16, port);
        return made(_CKind.sendPort);
      default:
        return made(_CKind.unsupported);
    }
  }
}
