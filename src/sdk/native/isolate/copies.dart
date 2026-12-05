// Copies of messages outside the heap, which the isolate that takes them makes
// objects of its own of.
//
// A copy has the number of objects and the first one, then each object: its
// size and its bytes. References to objects in the image, which every isolate
// shares, stay as they are; those to others become their indexes, shifted by 3
// and tagged with 2.
import 'dart:_compact_hash' show adoptCopy;
import 'dart:_heap/collector.dart' show allocate, remember;
import 'dart:_heap/layout.dart'
    show ClassKinds, ClassRecord, InboxMessage, Objects;
import 'dart:_heap/machine.dart'
    show addressOf, classTable, load32, load64, store32, store64;
import 'dart:_heap/objects.dart'
    show canReceiveNativeMessages, isUnsendable, objectAt, rehashExpando;
import 'dart:_heap/types.dart' show objectClassName;
import 'dart:developer' show UserTag;
import 'dart:ffi'
    show DynamicLibrary, Finalizable, Int64, Native, NativeFinalizer;
import 'dart:nativewrappers' show NativeFieldWrapperClass1;
import 'dart:typed_data';

@Native<Int64 Function(Int64, Int64)>(symbol: 'realloc')
external int _reallocate(int address, int bytes);

const _tag = 2, _tagBits = 7;

/// Where the record of the class of the object at [address] is.
int _recordOf(int address) {
  final table = classTable();
  return table + load32(table + load32(address) * 4);
}

/// The bytes of the object at [address] whose class has [record].
int _sizeOf(int address, int record) {
  final word = load32(record + ClassRecord.kind),
      fixed = word >> ClassKinds.sizeShift;
  if (word & ClassKinds.kindBits == ClassKinds.arrays)
    return fixed + load64(address + Objects.lengthOffset) * 8;
  if (word & ClassKinds.bytesFlag != 0)
    return fixed + load64(address + Objects.lengthOffset);
  return fixed;
}

/// Why [object] cannot be sent, if it cannot.
String? _refusal(Object object) {
  String a(String what) => '(object is a $what)';
  if (object is RawReceivePort) return a('ReceivePort');
  if (object is Finalizer) return a('Finalizer');
  if (object is NativeFinalizer) return a('NativeFinalizer');
  if (object is DynamicLibrary) return a('DynamicLibrary');
  if (object is UserTag) return a('UserTag');
  if (object is NativeFieldWrapperClass1) {
    return '(object extends NativeWrapper - Class: ${objectClassName(object)})';
  }
  if (object is Finalizable) {
    return '(object implements Finalizable - Class: ${objectClassName(object)})';
  }
  final kind = load32(_recordOf(addressOf(object)) + 4) & ClassKinds.kindBits;
  if (isUnsendable(object) || kind > ClassKinds.properties) {
    return 'object is unsendable - Class: ${objectClassName(object)} (see '
        'restrictions listed at `SendPort.send()` documentation for more '
        'information)';
  }
  return null;
}

/// Throws if [object] cannot be sent.
void _check(Object object) {
  if (_refusal(object) case final refusal?) {
    throw ArgumentError('Illegal argument in isolate message: $refusal\n');
  }
}

/// Tells [use] the offsets of the strong references of the object at
/// [address], whose class has [record].
void _forStrong(int address, int record, void Function(int offset) use) {
  final count = load32(record);
  for (var i = 0; i < count; i++) {
    use(load32(record + ClassRecord.offsets + i * 4));
  }
  if (load32(record + ClassRecord.kind) & ClassKinds.kindBits ==
      ClassKinds.arrays) {
    final length = load64(address + Objects.lengthOffset);
    for (var i = 0; i < length; i++) {
      use(Objects.elementsOffset + i * 8);
    }
  }
}

/// A copy of [data] in the heap, if it is typed data outside of it.
Object? _insideCopy(Object data) {
  if (data is! TypedData) return null;
  final record = _recordOf(addressOf(data));
  // Those in the heap are arrays, and views refer to them.
  if (load32(record) != 0 ||
      load32(record + ClassRecord.kind) & ClassKinds.bytesFlag != 0)
    return null;
  return switch (data) {
    Int8List() => Int8List.fromList(data),
    Uint8List() => Uint8List.fromList(data),
    Uint8ClampedList() => Uint8ClampedList.fromList(data),
    Int16List() => Int16List.fromList(data),
    Uint16List() => Uint16List.fromList(data),
    Int32List() => Int32List.fromList(data),
    Uint32List() => Uint32List.fromList(data),
    Int64List() => Int64List.fromList(data),
    Uint64List() => Uint64List.fromList(data),
    Float32List() => Float32List.fromList(data),
    Float64List() => Float64List.fromList(data),
    Int32x4List() => Int32x4List.fromList(data),
    Float32x4List() => Float32x4List.fromList(data),
    Float64x2List() => Float64x2List.fromList(data),
    _ => null,
  };
}

/// The offsets in a copied weak property and its original value.
typedef _Property = ({int keyAt, int valueAt, Object value});

/// Copies an object graph outside the heap.
///
/// The collector may move objects whenever something is allocated, so it keeps
/// objects rather than where they are, and reads an address only to use it
/// before the next allocation.
final class _Encoder {
  final Map<Object, int> _indexes = Map.identity();
  final List<Object> _objects = [];

  /// Where weak references are in the copy, and what they refer to, which is
  /// kept until the copy is done so that its address stays valid.
  final List<(int, Object?)> _weak = [];

  /// A property's value becomes reachable when its key first enters the copy.
  Map<Object, List<_Property>>? _waiting;

  /// The objects in the image that are known to be sendable.
  final Set<int> _checked = {};

  /// The bytes that move with the copy, once it is made.
  final List<_TransferableTypedDataImpl> _transferred = [];

  int _buffer = 0, _capacity = 0, _end = 0;

  /// The copy of [message], in memory that [_freeCopy] frees.
  int encode(Object? message) {
    try {
      _reserve(16);
      final root = message == null ? 0 : _reference(addressOf(message));
      for (var i = 0; i < _objects.length; i++) {
        final original = _objects[i];
        if (_waiting?.remove(original) case final entries?) {
          for (final entry in entries) {
            _activate(i, entry);
          }
        }
        _write(_insideCopy(original) ?? original);
      }
      for (final (at, target) in _weak) {
        final kept = target == null || _isKept(target);
        store64(_buffer + at, kept ? _reference(_addressOf(target)) : 0);
      }
      final count = _objects.length;
      store64(_buffer, _transferred.isEmpty ? count : ~count);
      store64(_buffer + 8, root);
    } on Object {
      _free(_buffer);
      rethrow;
    }
    for (final bytes in _transferred) {
      bytes._take();
    }
    return _buffer;
  }

  static bool _isFixed(int value) =>
      value == 0 ||
      value & 1 != 0 ||
      load32(value + Objects.flagsOffset) & Objects.fixedFlag != 0;

  bool _isKept(Object value) =>
      _isFixed(addressOf(value)) || _indexes.containsKey(value);

  static int _addressOf(Object? value) => value == null ? 0 : addressOf(value);

  /// Refuses what cannot be sent among the objects in the image that [value]
  /// reaches, which are shared rather than copied.
  void _checkFixed(int value) {
    final pending = [value];
    while (pending.isNotEmpty) {
      final address = pending.removeLast();
      if (address == 0 || address & 1 != 0 || !_checked.add(address)) continue;
      _check(objectAt(address));
      _forStrong(address, _recordOf(address), (offset) {
        final target = load64(address + offset);
        if (_isFixed(target)) pending.add(target);
      });
    }
  }

  /// What stands for the reference [value] in the copy.
  int _reference(int value) {
    if (_isFixed(value)) {
      _checkFixed(value);
      return value;
    }
    final object = objectAt(value);
    if (_indexes[object] case final index?) return index << 3 | _tag;
    _check(object);
    if (object is _TransferableTypedDataImpl) {
      if (object._isGone) {
        throw ArgumentError(
          'Illegal argument in isolate message : (TransferableTypedData has '
          'been transferred already)\n',
        );
      }
      _transferred.add(object);
    }
    final index = _objects.length;
    _indexes[object] = index;
    _objects.add(object);
    return index << 3 | _tag;
  }

  /// Makes room for [bytes] more, returning where they are.
  int _reserve(int bytes) {
    if (_end + bytes > _capacity) {
      var capacity = _capacity == 0 ? 256 : _capacity * 2;
      while (capacity < _end + bytes) {
        capacity *= 2;
      }
      final grown = _reallocate(_buffer, capacity);
      if (grown == 0) throw OutOfMemoryError();
      _buffer = grown;
      _capacity = capacity;
    }
    final at = _end;
    _end += bytes;
    return at;
  }

  void _write(Object object) {
    if (object case _TransferableTypedDataImpl bytes) {
      final at = _reserve(24);
      store64(_buffer + at, -16);
      store64(_buffer + at + 8, bytes._address);
      store64(_buffer + at + 16, bytes._length);
      return;
    }
    final record = _recordOf(addressOf(object));
    final size = _sizeOf(addressOf(object), record);
    final start = _reserve(8 + (size + 7 & ~7)) + 8;
    store64(_buffer + start - 8, size);
    final address = addressOf(object);
    for (var offset = 0; offset < size; offset += 8) {
      store64(_buffer + start + offset, load64(address + offset));
    }
    // Each reference may allocate, so the address is read again for each.
    _forStrong(addressOf(object), record, (offset) {
      final value = load64(addressOf(object) + offset);
      store64(_buffer + start + offset, _reference(value));
    });
    final kind = load32(record + ClassRecord.kind) & ClassKinds.kindBits;
    if (kind != ClassKinds.references && kind != ClassKinds.properties) return;
    final offsets = record + ClassRecord.offsets + load32(record) * 4;
    final first = load32(offsets), second = load32(offsets + 4);
    store64(_buffer + start + first, 0);
    store64(_buffer + start + second, 0);
    final target = load64(addressOf(object) + first);
    if (kind == ClassKinds.references) {
      _weak.add((start + first, target == 0 ? null : objectAt(target)));
    } else {
      store64(_buffer + start + load32(offsets + 8), 0);
      // A shared image key has no entry in the copied graph.
      if (_isFixed(target)) return;
      final key = objectAt(target);
      final property = (
        keyAt: start + first,
        valueAt: start + second,
        value: objectAt(load64(addressOf(object) + second)),
      );
      if (_indexes[key] case final index?) {
        _activate(index, property);
      } else {
        final waiting = _waiting ??= Map.identity();
        (waiting[key] ??= []).add(property);
      }
    }
  }

  /// Both slots stay empty until the copied graph reaches this key.
  void _activate(int key, _Property entry) {
    store64(_buffer + entry.keyAt, key << 3 | _tag);
    store64(_buffer + entry.valueAt, _reference(addressOf(entry.value)));
  }
}

int _encode(Object? message) => _Encoder().encode(message);

/// A negative count marks a message with native buffers. A record with a
/// negative size owns its buffer until the receiving isolate takes it.
void _freeCopy(int data) {
  if (canReceiveNativeMessages() && data & InboxMessage.fromC != 0) {
    return _freeFromC(data - InboxMessage.fromC);
  }
  final count = load64(data);
  if (count < 0) {
    var at = data + 16;
    for (var i = 0; i < ~count; i++) {
      final size = load64(at);
      if (size < 0) _free(load64(at + 8));
      at += 8 + (size.abs() + 7 & ~7);
    }
  }
  _free(data);
}

/// Makes objects of the copy [data] and releases its native storage.
Object? _decode(int data) {
  // Only messages come from C.
  if (canReceiveNativeMessages() && data & InboxMessage.fromC != 0) {
    return _decodeFromC(data - InboxMessage.fromC);
  }
  try {
    return _decodeObjects(data);
  } finally {
    _freeCopy(data);
  }
}

Object? _decodeObjects(int data) {
  final header = load64(data), count = header < 0 ? ~header : header;
  final objects = List<Object?>.filled(count, null);
  final starts = List<int>.filled(count, 0);
  var at = data + 16;
  for (var i = 0; i < count; i++) {
    final size = load64(at);
    if (size < 0) {
      final bytes = _TransferableTypedDataImpl(load64(at + 8), load64(at + 16));
      store64(at + 8, 0);
      objects[i] = bytes;
      bytes._countBytes();
    } else {
      starts[i] = at + 8;
      objects[i] = objectAt(_make(at + 8, size));
    }
    at += 8 + (size.abs() + 7 & ~7);
  }
  Object? resolve(int value) => value & _tagBits == _tag
      ? objects[value >> 3]
      : value == 0
      ? null
      : objectAt(value);
  for (var i = 0; i < count; i++) {
    if (starts[i] != 0) _connect(objects[i]!, starts[i], resolve);
  }
  final root = resolve(load64(data + 8));
  // A map or set key may use an Expando from this copy in its hashCode.
  for (final object in objects) {
    if (object is Expando<dynamic>) rehashExpando(object);
  }
  for (final object in objects) adoptCopy(object!);
  return root;
}

/// An object like the one copied at [from], of [size] bytes, without the
/// references it holds. It creates no other objects.
int _make(int from, int size) {
  final address = allocate(size);
  if (address == 0) throw OutOfMemoryError();
  store32(address, load32(from));
  for (var offset = 8; offset < size; offset += 8) {
    store64(address + offset, load64(from + offset));
  }
  final record = _recordOf(address);
  final count = load32(record),
      kind = load32(record + ClassRecord.kind) & ClassKinds.kindBits;
  // Weak payloads and the collector link must start clear across allocations.
  final weak = switch (kind) {
    ClassKinds.references => 2,
    ClassKinds.properties => 3,
    _ => 0,
  };
  for (var i = 0; i < count + weak; i++) {
    store64(address + load32(record + ClassRecord.offsets + i * 4), 0);
  }
  if (kind == ClassKinds.arrays) {
    final length = load64(address + Objects.lengthOffset);
    for (var i = 0; i < length; i++) {
      store64(address + Objects.elementsOffset + i * 8, 0);
    }
  }
  return address;
}

/// Sets the references of [object] as the copy at [from] tells. It finds where
/// [object] is for each, as making the function that sets them may move it.
void _connect(Object object, int from, Object? Function(int) resolve) {
  final record = _recordOf(addressOf(object));
  final count = load32(record),
      kind = load32(record + ClassRecord.kind) & ClassKinds.kindBits;
  void set(int offset) {
    final value = resolve(load64(from + offset));
    final address = addressOf(object);
    store64(address + offset, value == null ? 0 : addressOf(value));
    remember(address);
  }

  for (var i = 0; i < count; i++) {
    set(load32(record + ClassRecord.offsets + i * 4));
  }
  if (kind == ClassKinds.arrays) {
    final length = load64(addressOf(object) + Objects.lengthOffset);
    for (var i = 0; i < length; i++) {
      set(Objects.elementsOffset + i * 8);
    }
  } else if (kind == ClassKinds.references || kind == ClassKinds.properties) {
    final weak = record + ClassRecord.offsets + count * 4;
    set(load32(weak));
    if (kind == ClassKinds.properties) set(load32(weak + 4));
  }
}
