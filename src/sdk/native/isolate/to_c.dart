// Messages to native ports, which are given to their handlers as
// `Dart_CObject`s.
import 'dart:_heap/machine.dart' show store8, store32, store64;
import 'dart:_heap/objects.dart' show storeDouble;
import 'dart:_internal' show ClassID;

@Native<Int32 Function(Int64)>(symbol: 'pthread_cond_signal')
external int _signal(int condition);

// The inbox of a native port, as `Dart_NewNativePort` makes it: its lock, what
// its threads wait on, its first and last message, a place for a new thread,
// how many threads it has, how many of those wait, how many it may have, and
// the function of its threads.
const _nativeCondition = 64, _nativeFirst = 128, _nativeLast = 136;
const _nativeThread = 168, _nativeWorkers = 176, _nativeIdle = 184;
const _nativeMaxWorkers = 192, _nativeWorkerFunction = 200;

/// What tells inboxes of native ports apart.
const _nativeInbox = 1;

// A copy of a `Dart_CObject`, as `Dart_PostCObject` makes them for native
// ports, and the size of the copies of a message.
const _copySize = 72, _copiesBytes = 16;

/// Gives [data], copies of a message that [_ToC] made, to the handler of the
/// native port [port], whose inbox is [inbox], if C can still post to it, in
/// [entry], which was made before the locks are held. Gives whether it did.
bool _sendToNative(int port, int inbox, int data, int entry) {
  final ports = nativePorts();
  _lock(ports);
  if (_inboxOf(port) != inbox) {
    _unlock(ports);
    _free(entry);
    _freeCopiesForC(data);
    return false;
  }
  final native = inbox - _nativeInbox;
  _lock(native);
  store64(entry + _nextMessage, 0);
  store64(entry + _messagePort, port);
  store64(entry + _messageData, data);
  final last = load64(native + _nativeLast);
  store64(last == 0 ? native + _nativeFirst : last + _nextMessage, entry);
  store64(native + _nativeLast, entry);
  _startWorker(native);
  _unlock(native);
  _unlock(ports);
  return true;
}

/// Starts a thread for the native port of [native], whose lock is held and
/// which has a message, unless one of its threads waits, or it has as many
/// as it may. If none can start, the next message tries again.
void _startWorker(int native) {
  final idle = load64(native + _nativeIdle);
  if (idle != 0) {
    _signal(native + _nativeCondition);
    return;
  }
  final workers = load64(native + _nativeWorkers);
  final most = load64(native + _nativeMaxWorkers);
  if (most > 0 && workers >= most) return;
  final thread = native + _nativeThread;
  final function = load64(native + _nativeWorkerFunction);
  if (_createThread(thread, 0, function, native) != 0) return;
  store64(native + _nativeWorkers, workers + 1);
  _detachThread(load64(thread));
}

/// Frees the copies [data] of a message that was not given to C.
void _freeCopiesForC(int data) {
  for (var copy = load64(data); copy != 0;) {
    final before = load64(copy + _before);
    _free(load64(copy + _copied));
    _free(copy);
    copy = before;
  }
  _free(data);
}

/// Makes the `Dart_CObject`s of a message, as the official runtime does for
/// native ports.
final class _ToC {
  /// The copies made, for objects that are there more than once.
  final Map<Object, int> _made = Map.identity();

  /// The copies of the message, as `Dart_PostCObject` has them.
  final int _data = _allocate(_copiesBytes);

  int encode(Object? message) {
    if (_data == 0) throw OutOfMemoryError();
    store64(_data, 0);
    // Nothing is consumed unless all of it can be given.
    try {
      _checkForC(message, Set.identity());
    } catch (_) {
      _free(_data);
      rethrow;
    }
    try {
      store64(_data + _rootCopy, _object(message));
    } catch (_) {
      _freeCopiesForC(_data);
      rethrow;
    }
    // Only once all of it has been copied are the transferables consumed.
    for (final transferable in _transferred) {
      transferable._isGone = true;
      _free(transferable._address);
    }
    return _data;
  }

  /// The transferables of the message, which are consumed once it is copied.
  final List<_TransferableTypedDataImpl> _transferred = [];

  /// A new `Dart_CObject` of [kind], one of the copies.
  int _new(int kind) {
    final copy = _allocate(_copySize);
    if (copy == 0) throw OutOfMemoryError();
    for (var offset = 0; offset < _copySize; offset += 8) {
      store64(copy + offset, 0);
    }
    store32(copy, kind);
    store64(copy + _before, load64(_data));
    store64(_data, copy);
    return copy;
  }

  /// Memory for [bytes] that [copy] points to at [offset], and frees.
  int _bytes(int copy, int bytes, int offset) {
    final address = _allocate(bytes == 0 ? 1 : bytes);
    if (address == 0) throw OutOfMemoryError();
    store64(copy + _copied, address);
    store64(copy + offset, address);
    return address;
  }

  int _object(Object? object) {
    if (object != null) {
      if (_made[object] case final made?) return made;
    }
    switch (object) {
      case null:
        return _new(_null);
      case bool():
        final copy = _new(_bool);
        store8(copy + 8, object ? 1 : 0);
        return copy;
      case int() when object >= -0x40000000 && object < 0x40000000:
        final copy = _new(_int32);
        store32(copy + 8, object);
        return copy;
      case int():
        final copy = _new(_int64);
        store64(copy + 8, object);
        return copy;
      case double():
        final copy = _new(_double);
        storeDouble(copy + 8, object);
        return copy;
      // The official runtime gives what is not UTF-16 as unsupported.
      case String() when _hasLoneSurrogate(object):
        return _made[object] = _new(_unsupportedKind);
      case String():
        return _made[object] = _text(object);
      case TypedData():
        return _made[object] = _typed(object, _typedKind(object));
      case _TransferableTypedDataImpl():
        _transferred.add(object);
        return _made[object] = _uint8s(object._address, object._length);
      case List() when _isArray(object):
        return _list(object);
      case _SendPortImpl():
        final copy = _new(_sendPort);
        store64(copy + 8, object._number);
        store64(copy + 16, object._origin);
        object.nativePort;
        return _made[object] = copy;
      case _CapabilityImpl():
        final copy = _new(_capability);
        store64(copy + 8, object._number);
        return _made[object] = copy;
    }
    throw ArgumentError.value(
      object,
      null,
      'is a regular instance reachable via ',
    );
  }

  int _text(String text) {
    final bytes = _utf8(text);
    final copy = _new(_string);
    final address = _bytes(copy, bytes.length + 1, 8);
    for (var i = 0; i < bytes.length; i++) {
      store8(address + i, bytes[i]);
    }
    store8(address + bytes.length, 0);
    return copy;
  }

  int _typed(TypedData data, int kind) {
    final copy = _new(_typedData);
    final bytes = data.lengthInBytes;
    store32(copy + 8, kind);
    store64(copy + 16, bytes ~/ data.elementSizeInBytes);
    final address = _bytes(copy, bytes, 24);
    final from = data.buffer.asUint8List(data.offsetInBytes, bytes);
    for (var i = 0; i < bytes; i++) {
      store8(address + i, from[i]);
    }
    return copy;
  }

  /// A copy of the [length] bytes at [from], as a list of `Uint8`.
  int _uint8s(int from, int length) {
    final copy = _new(_typedData);
    store32(copy + 8, 2);
    store64(copy + 16, length);
    _copyBytes(_bytes(copy, length, 24), from, length);
    return copy;
  }

  int _list(List<Object?> list) {
    final copy = _new(_array);
    _made[list] = copy;
    final length = list.length;
    store64(copy + 8, length);
    final elements = _bytes(copy, length * 8, 16);
    for (var i = 0; i < length; i++) {
      store64(elements + i * 8, _object(list[i]));
    }
    return copy;
  }
}

/// Whether [list] is one of the lists of the core library, which are all that
/// the official runtime gives C as arrays.
bool _isArray(List<Object?> list) {
  final id = ClassID.getID(list);
  return id == ClassID.cidArray ||
      id == ClassID.cidGrowableObjectArray ||
      id == ClassID.cidImmutableArray;
}

/// The kind of `Dart_CObject` that the official runtime gives for objects
/// that C cannot take.
const _unsupportedKind = 12;

/// Whether [text] has a surrogate that is not in a pair.
bool _hasLoneSurrogate(String text) {
  for (var i = 0; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    if (unit & 0xf800 != 0xd800) continue;
    if (unit >= 0xdc00 || i + 1 == text.length) return true;
    if (text.codeUnitAt(i + 1) & 0xfc00 != 0xdc00) return true;
    i++;
  }
  return false;
}

/// Throws what [_ToC] throws for [object], without consuming any of it.
/// [seen] has the lists that are being checked.
void _checkForC(Object? object, Set<Object> seen) {
  switch (object) {
    case _TransferableTypedDataImpl(_isGone: true):
      throw ArgumentError.value(
        object,
        null,
        'TransferableTypedData has been transferred already',
      );
    case null || bool() || num() || String() || TypedData():
    case TransferableTypedData() || _SendPortImpl() || _CapabilityImpl():
      return;
    case List() when !_isArray(object):
      // The official runtime takes no other lists, so their members are not
      // run.
      throw ArgumentError.value(
        object,
        null,
        'is a regular instance reachable via ',
      );
    case List() when seen.add(object):
      for (var i = 0; i < object.length; i++) {
        _checkForC(object[i], seen);
      }
    case List():
      return;
    default:
      throw ArgumentError.value(
        object,
        null,
        'is a regular instance reachable via ',
      );
  }
}

/// The UTF-8 of [text].
List<int> _utf8(String text) {
  final bytes = <int>[];
  for (final point in text.runes) {
    if (point < 0x80) {
      bytes.add(point);
    } else if (point < 0x800) {
      bytes.addAll([0xc0 | point >> 6, 0x80 | point & 0x3f]);
    } else if (point < 0x10000) {
      bytes.addAll([
        0xe0 | point >> 12,
        0x80 | point >> 6 & 0x3f,
        0x80 | point & 0x3f,
      ]);
    } else {
      bytes.addAll([
        0xf0 | point >> 18,
        0x80 | point >> 12 & 0x3f,
        0x80 | point >> 6 & 0x3f,
        0x80 | point & 0x3f,
      ]);
    }
  }
  return bytes;
}

/// The kind of [data] among typed data of `Dart_CObject`.
int _typedKind(TypedData data) => switch (data) {
  Int8List() => 1,
  Uint8ClampedList() => 3,
  Uint8List() => 2,
  Int16List() => 4,
  Uint16List() => 5,
  Int32List() => 6,
  Uint32List() => 7,
  Int64List() => 8,
  Uint64List() => 9,
  Float32List() => 10,
  Float64List() => 11,
  Int32x4List() => 12,
  Float32x4List() => 13,
  Float64x2List() => 14,
  _ => 0,
};
