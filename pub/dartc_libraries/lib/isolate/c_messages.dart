part of 'internal.dart';

/// The word for the root of a message with objects of C. No value has it.
///
/// Each starts with its kind. Then follow a word for a number, two for a port,
/// the length and the bytes of a text, the length of a list and its elements,
/// the kind, the length and the bytes of numbers, and for what C still has all
/// words that it gave.
const _isFromC = -2;

// These run on threads that no isolate knows. They must not touch an object or a
// variable.

/// `Dart_PostCObject`. Gives 1 if the message is on its way.
int postCObject(int port, int object) {
  if (port == 0) return 0;
  final length = _cSize(object);
  final message = length < 0 ? 0 : _reserve(port, length);
  if (message == 0) return 0;
  _flatten(object, loadInt64(message + _addressStart));
  return _send(port, message, length);
}

/// `Dart_PostInteger`.
int postInteger(int port, int value) {
  final message = port == 0 ? 0 : _reserve(port, 16);
  if (message == 0) return 0;
  final address = loadInt64(message + _addressStart);
  store64(address, _CKind.int64);
  store64(address + 8, value);
  return _send(port, message, 16);
}

/// Reserves a message to [port] with [length] bytes for objects, or gives 0 if
/// nobody would get it.
int _reserve(int port, int length) {
  if (loadInt64(port + 8) == noReceiver) return 0;
  final isInside = length <= _mostInside;
  final size = _copiesStart + (isInside ? length : 0);
  final message = reserveMessage(loadInt64(port), size);
  if (message == 0) return 0;
  store64(message + 8, loadInt64(port + 8));
  store64(message + _rootStart, _isFromC);
  store64(
    message + _addressStart,
    isInside ? message + _copiesStart : mapMemory(length),
  );
  store64(message + _lengthStart, length);
  return message;
}

int _send(int port, int message, int length) {
  final size = _copiesStart + (length <= _mostInside ? length : 0);
  postMessage(loadInt64(port), message, size);
  return 1;
}

/// How many bytes [_flatten] writes, or less than zero if it cannot.
int _cSize(int object) {
  switch (loadUint32(object)) {
    case _CKind.none:
      return 8;
    case _CKind.boolean ||
        _CKind.int32 ||
        _CKind.int64 ||
        _CKind.double ||
        _CKind.capability:
      return 16;
    case _CKind.sendPort:
      return 24;
    case _CKind.string:
      return 16 + _aligned(_textLength(loadInt64(object + 8)));
    case _CKind.array:
      var size = 16;
      final count = loadInt64(object + 8), elements = loadInt64(object + 16);
      for (var i = 0; i < count; i++) {
        final element = _cSize(loadInt64(elements + 8 * i));
        if (element < 0) return -1;
        size += element;
      }
      return size;
    case _CKind.typedData:
      final kind = loadUint32(object + 8);
      return _numberBytes(kind) == 0
          ? -1
          : 24 + _aligned(loadInt64(object + 16) * _numberBytes(kind));
    case _CKind.externalTypedData || _CKind.unmodifiableExternalTypedData:
      return _numberBytes(loadUint32(object + 8)) == 0 ? -1 : _CKind.bytes;
    case _CKind.nativePointer:
      return _CKind.bytes;
    default:
      return -1;
  }
}

/// [_NumberKind.bytes] for the kind at [index], or 0 if there is none.
int _numberBytes(int index) => switch (index) {
  < 0 => 0,
  < 4 => 1,
  < 6 => 2,
  < 8 || 10 => 4,
  < 12 => 8,
  < 15 => 16,
  _ => 0,
};

int _textLength(int text) {
  var length = 0;
  while (loadUint8(text + length) != 0) {
    length++;
  }
  return length;
}

/// Writes [object] and all that it leads to at [to]. Gives where that ends.
int _flatten(int object, int to) {
  final kind = loadUint32(object);
  store64(to, kind);
  switch (kind) {
    case _CKind.none:
      return to + 8;
    case _CKind.boolean:
      store64(to + 8, loadUint8(object + 8));
      return to + 16;
    case _CKind.string:
      final text = loadInt64(object + 8), length = _textLength(text);
      store64(to + 8, length);
      return _flattenBytes(text, length, to + 16);
    case _CKind.array:
      final count = loadInt64(object + 8), elements = loadInt64(object + 16);
      store64(to + 8, count);
      var end = to + 16;
      for (var i = 0; i < count; i++) {
        end = _flatten(loadInt64(elements + 8 * i), end);
      }
      return end;
    case _CKind.typedData:
      final numbers = loadUint32(object + 8), count = loadInt64(object + 16);
      store64(to + 8, numbers);
      store64(to + 16, count);
      final length = count * _numberBytes(numbers);
      return _flattenBytes(loadInt64(object + 24), length, to + 24);
    case _CKind.externalTypedData ||
        _CKind.unmodifiableExternalTypedData ||
        _CKind.nativePointer:
      return _flattenBytes(object + 8, _CKind.bytes - 8, to + 8);
    case _CKind.sendPort:
      store64(to + 8, loadInt64(object + 8));
      store64(to + 16, loadInt64(object + 16));
      return to + 24;
    default:
      store64(to + 8, loadInt64(object + 8));
      return to + 16;
  }
}

int _flattenBytes(int from, int length, int to) {
  Bytes.at(to, length).copy(0, Bytes.at(from, length), 0, length);
  return to + _aligned(length);
}

/// Makes values of what [postCObject] wrote, and calls what C wants to be called
/// when it can have its memory again.
final class _CReader(
  var int _at, {

  /// Else only the calls matter.
  required final bool isDelivered,
}) {
  int _word() {
    final word = loadInt64(_at);
    _at += 8;
    return word;
  }

  Bytes _bytes(int length) {
    final bytes = Bytes.unset(length)
      ..copy(0, Bytes.at(_at, length), 0, length);
    _at += _aligned(length);
    return bytes;
  }

  Object? read() {
    switch (_word()) {
      case _CKind.none:
        return null;
      case _CKind.boolean:
        return _word() != 0;
      case _CKind.int32:
        return _word().toSigned(32);
      case _CKind.int64:
        return _word();
      case _CKind.double:
        return doubleFromBits(_word());
      case _CKind.string:
        final length = _word();
        return textOf(_bytes(length), 0, length);
      case _CKind.array:
        final length = _word();
        return [for (var i = 0; i < length; i++) read()];
      case _CKind.typedData:
        final kind = _NumberKind.values[_word()], count = _word();
        return kind.on(bufferOf(_bytes(count * kind.bytes)));
      case _CKind.externalTypedData:
        return _readLent();
      case _CKind.unmodifiableExternalTypedData:
        return _NumberKind.unmodifiable(_readLent());
      case _CKind.sendPort:
        final port = _word();
        _word();
        return port == 0 ? null : portOf(port);
      case _CKind.capability:
        return _Capability._(0, _word());
      default:
        return _readPointer();
    }
  }

  /// C gets its memory back at once.
  TypedData _readLent() {
    final kind = _NumberKind.values[_word().toUnsigned(32)], count = _word();
    final data = _word(), peer = _word(), callback = _word();
    final length = isDelivered ? count * kind.bytes : 0;
    final bytes = Bytes.unset(length)
      ..copy(0, Bytes.at(data, length), 0, length);
    callFunction(callback, 0, peer);
    return kind.on(bufferOf(bytes));
  }

  int _readPointer() {
    final pointer = _word();
    _word();
    final callback = _word();
    _at += 16;
    if (!isDelivered) callFunction(callback, 0, pointer);
    return pointer;
  }
}
