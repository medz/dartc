// Messages that C posts with `Dart_PostCObject`, and the ports it can post to.
import 'dart:_heap/machine.dart' show load8, load32Signed, load64, store64;
import 'dart:_heap/objects.dart' show listAt, loadDouble, nativePorts;
import 'dart:_internal'
    show
        allocateOneByteString,
        allocateTwoByteString,
        writeIntoOneByteString,
        writeIntoTwoByteString;
import 'dart:ffi'
    show
        NativeFunction,
        NativeFunctionPointer,
        Pointer,
        Uint8,
        Uint8Pointer,
        Void;

// The ports that C can post to, as `Dart_PostCObject` reads them: a lock and
// the first of them, each with the next one, its number and its inbox.
const _firstPort = 64, _nextPort = 0, _portNumber = 8, _portInbox = 16;
const _portBytes = 24, _lastIsolatePort = 88;

/// Publishes a port while its owner is open. The owning isolate calls this
/// exactly once for every port it shares.
void _share(int inbox, int number) {
  final entry = _allocate(_portBytes);
  if (entry == 0) throw OutOfMemoryError();
  final ports = nativePorts();
  _lock(ports);
  store64(entry + _nextPort, load64(ports + _firstPort));
  store64(entry + _portNumber, number);
  store64(entry + _portInbox, inbox);
  store64(ports + _firstPort, entry);
  _unlock(ports);
}

/// The inbox of the port [number] that C can post to, or 0. The lock of the
/// ports is held.
int _inboxOf(int number) {
  final ports = nativePorts();
  for (
    var entry = load64(ports + _firstPort);
    entry != 0;
    entry = load64(entry + _nextPort)
  ) {
    if (load64(entry + _portNumber) == number) {
      return load64(entry + _portInbox);
    }
  }
  return 0;
}

/// Withdraws one port, or every port of an inbox before the inbox is freed.
void _unshare(int inbox, {int? number}) {
  final ports = nativePorts();
  _lock(ports);
  var link = ports + _firstPort;
  for (var entry = load64(link); entry != 0; entry = load64(link)) {
    final found = load64(entry + _portNumber);
    if (load64(entry + _portInbox) == inbox &&
        (number == null || number == found)) {
      store64(link, load64(entry + _nextPort));
      _free(entry);
    } else {
      link = entry + _nextPort;
    }
  }
  _unlock(ports);
}

/// The send port that C knows as [number], of [origin] if that is given.
_SendPortImpl _portOf(int number, [int? origin]) {
  final ports = nativePorts();
  _lock(ports);
  final inbox = _inboxOf(number);
  _unlock(ports);
  final native = inbox & _nativeInbox != 0;
  return _SendPortImpl(
    number,
    origin ?? (inbox == 0 || native ? 0 : _groupOrigin),
    native,
  );
}

/// What tells data of messages from C apart from copies of objects.
const _fromC = 1;

// A copy of a `Dart_CObject`: its bytes, the copy of what it points to, where
// it was and the copy made before. The copies of a message have the last copy
// made and that of the object posted.
const _copied = 48, _before = 64, _rootCopy = 8;

// Kinds of `Dart_CObject`.
const _null = 0, _bool = 1, _int32 = 2, _int64 = 3, _double = 4, _string = 5;
const _array = 6, _typedData = 7, _external = 8, _sendPort = 9;
const _capability = 10, _nativePointer = 11, _unmodifiable = 13;

/// Makes objects of the copies [data] of what C posted, and frees them.
Object? _decodeFromC(int data) {
  final made = <int, Object?>{};
  try {
    return _makeFromC(load64(data + _rootCopy), made);
  } catch (_) {
    // The external data not yet made is given up.
    for (var copy = load64(data); copy != 0; copy = load64(copy + _before)) {
      if (load32Signed(copy) case _external || _unmodifiable) {
        _finalizeExternal(copy);
      }
    }
    rethrow;
  } finally {
    _freeFromC(data, delivered: true);
  }
}

Object? _makeFromC(int copy, Map<int, Object?> made) {
  if (made.containsKey(copy)) return made[copy];
  final Object? object = switch (load32Signed(copy)) {
    _null => null,
    _bool => load8(copy + 8) != 0,
    _int32 => load32Signed(copy + 8),
    _int64 => load64(copy + 8),
    _double => loadDouble(copy + 8),
    _string => _postedTextFromC(load64(copy + _copied)),
    _typedData => _bytesFromC(copy, load64(copy + _copied)),
    _external || _unmodifiable => _externalFromC(copy),
    _sendPort => _portOf(load64(copy + 8), load64(copy + 16)),
    _capability => _CapabilityImpl(load64(copy + 8)),
    _nativePointer => load64(copy + 8),
    _ => null,
  };
  made[copy] = object;
  if (load32Signed(copy) == _array) {
    final length = load64(copy + 8), elements = load64(copy + _copied);
    final list = List<dynamic>.filled(length, null);
    made[copy] = list;
    for (var i = 0; i < length; i++) {
      list[i] = _makeFromC(load64(elements + i * 8), made);
    }
    return list;
  }
  return object;
}

/// Builds a string directly from the checked UTF-8 copy at [address].
String _postedTextFromC(int address) {
  var end = address, length = 0, wide = false;
  while (true) {
    final first = load8(end);
    if (first == 0) break;
    final width = _cTextWidth(first);
    end += width;
    length += width == 4 ? 2 : 1;
    // C3 BF is U+00FF, the last Latin-1 code point.
    wide |= first >= 0xc4;
  }
  if (length == 0) return '';

  final text = wide
      ? allocateTwoByteString(length)
      : allocateOneByteString(length);
  var index = 0;
  for (var at = address; at < end;) {
    final first = load8(at);
    final width = _cTextWidth(first);
    final point = _cTextPoint(at, first, width);
    at += width;
    if (!wide) {
      writeIntoOneByteString(text, index++, point);
      continue;
    }
    if (width == 4) {
      writeIntoTwoByteString(text, index++, 0xd7c0 + (point >> 10));
      writeIntoTwoByteString(text, index++, 0xdc00 + (point & 0x3ff));
    } else {
      writeIntoTwoByteString(text, index++, point);
    }
  }
  return text;
}

/// Reads a NUL-terminated C API string with the existing unchecked decoding.
String _textFromC(int address) {
  final points = <int>[];
  for (var at = address; ;) {
    final first = load8(at);
    if (first == 0) return String.fromCharCodes(points);
    final width = _cTextWidth(first);
    points.add(_cTextPoint(at, first, width));
    at += width;
  }
}

int _cTextWidth(int first) =>
    first < 0x80 ? 1 : (first < 0xe0 ? 2 : (first < 0xf0 ? 3 : 4));

int _cTextPoint(int at, int first, int width) {
  if (width == 1) return first;
  final second = load8(at + 1) & 0x3f;
  if (width == 2) return (first & 0x3f) << 6 | second;
  final third = load8(at + 2) & 0x3f;
  if (width == 3) return (first & 0x1f) << 12 | second << 6 | third;
  final fourth = load8(at + 3) & 0x3f;
  return (first & 0xf) << 18 | second << 12 | third << 6 | fourth;
}

/// Typed data of the kind and length that [copy] has, with the bytes at
/// [address].
TypedData _bytesFromC(int copy, int address) {
  final length = load64(copy + 16);
  final TypedData data = switch (load32Signed(copy + 8)) {
    1 => Int8List(length),
    2 => Uint8List(length),
    3 => Uint8ClampedList(length),
    4 => Int16List(length),
    5 => Uint16List(length),
    6 => Int32List(length),
    7 => Uint32List(length),
    8 => Int64List(length),
    9 => Uint64List(length),
    10 => Float32List(length),
    11 => Float64List(length),
    12 => Int32x4List(length),
    13 => Float32x4List(length),
    _ => Float64x2List(length),
  };
  final bytes = data.lengthInBytes;
  if (bytes > 0) {
    data.buffer.asUint8List().setAll(
      0,
      Pointer<Uint8>.fromAddress(address).asTypedList(bytes),
    );
  }
  return data;
}

/// The external typed data of [copy]: a list of the bytes that C has, whose
/// finalizer of C is called once the list is collected, or at the end, as
/// the official runtime has it.
TypedData _externalFromC(int copy) {
  final kind = load32Signed(copy + 8), length = load64(copy + 16);
  final address = load64(copy + 24);
  final TypedData data = switch (kind) {
    1 => listAt<Int8List>(address, length),
    2 => listAt<Uint8List>(address, length),
    3 => listAt<Uint8ClampedList>(address, length),
    4 => listAt<Int16List>(address, length),
    5 => listAt<Uint16List>(address, length),
    6 => listAt<Int32List>(address, length),
    7 => listAt<Uint32List>(address, length),
    8 => listAt<Int64List>(address, length),
    9 => listAt<Uint64List>(address, length),
    10 => listAt<Float32List>(address, length),
    11 => listAt<Float64List>(address, length),
    12 => listAt<Int32x4List>(address, length),
    13 => listAt<Float32x4List>(address, length),
    _ => listAt<Float64x2List>(address, length),
  };
  final callback = load64(copy + 40);
  if (callback != 0) {
    _finalizeWith(data, callback, load64(copy + 32), data.lengthInBytes);
    // Only now is it no longer the message's to finalize: if the above
    // throws, the message still gives it up.
    store64(copy + 40, 0);
  }
  if (load32Signed(copy) == _external) return data;
  return switch (data) {
    Int8List() => data.asUnmodifiableView(),
    Uint8ClampedList() => data.asUnmodifiableView(),
    Uint8List() => data.asUnmodifiableView(),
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

/// Calls the finalizer of C of the external typed data of [copy], once.
void _finalizeExternal(int copy) {
  final function = load64(copy + 40);
  store64(copy + 40, 0);
  _finalize(function, load64(copy + 32));
}

/// Calls the finalizer at [function] of C, if there is one, for [peer].
void _finalize(int function, int peer) {
  if (function == 0) return;
  final finalize =
      Pointer<
            NativeFunction<Void Function(Pointer<Void>, Pointer<Void>)>
          >.fromAddress(function)
          .asFunction<void Function(Pointer<Void>, Pointer<Void>)>();
  finalize(Pointer.fromAddress(0), Pointer.fromAddress(peer));
}

/// Frees the copies [data] of what C posted. If they were not [delivered],
/// the finalizers of C that they have are called, as they would be by the
/// official runtime.
void _freeFromC(int data, {bool delivered = false}) {
  for (var copy = load64(data); copy != 0;) {
    if (!delivered) {
      switch (load32Signed(copy)) {
        case _external || _unmodifiable:
          _finalizeExternal(copy);
        case _nativePointer:
          _finalize(load64(copy + 24), load64(copy + 8));
      }
    }
    final before = load64(copy + _before);
    _free(load64(copy + _copied));
    _free(copy);
    copy = before;
  }
  _free(data);
}
