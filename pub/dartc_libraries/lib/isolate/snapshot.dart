/// Copies of objects in files. Only the compiler needs them, so the library of
/// isolates does without.
library;

import 'package:dartc_libraries/primitives.dart';
import 'package:dartc_libraries/system/system.dart';
import 'package:dartc_libraries/typed_data/typed_data.dart';
import 'package:dartc_libraries/typed_data/views.dart' show bufferOf;

import 'package:dartc_libraries/isolate/copies.dart';
import 'package:dartc_libraries/isolate/internal.dart' show restore;

/// Gives [write] the bytes of a copy of [root], an object, and of all that it
/// leads to. Only the same program can make objects of them again, with
/// [readSnapshot]. Unlike for a message, the copy is never in memory as a whole.
void writeSnapshot(Object root, void Function(Uint8List) write) {
  holdObjects(1);
  final snapshot = _Snapshot(write);
  try {
    snapshot.run(root);
  } finally {
    snapshot.leave();
    holdObjects(-1);
  }
}

/// The object that [writeSnapshot] wrote in [length] bytes, which [readInto]
/// puts into the memory that it gets.
Object? readSnapshot(int length, void Function(Uint8List) readInto) {
  final memory = needMemory(length + objectsStart);
  try {
    final end = memory + objectsStart + length;
    readInto(
      bufferOf(.at(memory + objectsStart, length)).asUint8List(0, length),
    );
    final size = end - 2 * wordBytes;
    store64(memory, loadInt64(size));
    store64(memory + chainStart, loadInt64(size + wordBytes));
    return restore(memory, length + objectsStart - 2 * wordBytes, isCopy);
  } finally {
    freeMemory(memory);
  }
}

/// Copies objects in the order in which others first lead to them. A place is
/// known long before the copy is made. All that this needs for itself is in
/// memory of C: there is little left, and the collector would free it late.
final class _Snapshot(final void Function(Uint8List) _write) extends Copies {
  static const _least = 1 << 20;

  /// The addresses of the objects that have a place. Bytes that are in no object
  /// have theirs, all bits inverted, and then their number.
  final _waiting = _Queue();

  /// The place behind all that have one, and that of what is copied now.
  int _end = 0, _place = 0;

  /// The bytes that are not written yet.
  var _bytes = Bytes.unset(2 * _least);
  int _used = 0;

  /// The place of the last reference in words.
  int _chain = 0;

  /// For each object how far it is from the first one, and its place, both in
  /// words, or the number of a constant. At most three of four are in use.
  late int _table;
  int _size = 1 << 12, _count = 0;
  late final int _first;
  static const _placeBits = 30, _isFixed = 1 << _placeBits - 1;

  this {
    _table = _newTable();
  }

  int _newTable() {
    final table = needMemory(_size);
    Bytes.at(table, _size).fill(0, _size, 0);
    return table;
  }

  int _keyOf(int address) =>
      (address - _first >> 3) + (1 << 63 - _placeBits) << _placeBits;

  /// Where the entry with [key] is, or a free one for it.
  int _entryOf(int key) {
    var at = (key * 0x9e3779b97f4a7c15 >>> 32) * 8 & _size - 8;
    while (true) {
      final other = loadInt64(_table + at);
      if (other == 0 || (other ^ key) >>> _placeBits == 0) return _table + at;
      at = at + 8 & _size - 8;
    }
  }

  void _makeRoom() {
    final old = _table, size = _size;
    _size *= 2;
    _table = _newTable();
    for (var at = old; at < old + size; at += 8) {
      final entry = loadInt64(at);
      if (entry != 0) store64(_entryOf(entry & -1 << _placeBits), entry);
    }
    freeMemory(old);
  }

  void leave() {
    freeMemory(_table);
    _waiting.leave();
  }

  void run(Object root) {
    _placeOf(_first = wordOf(root));
    while (_waiting.isNotEmpty) {
      final address = _waiting.take();
      address < 0 ? _addBytes(~address, _waiting.take()) : _add(address);
    }
    for (final note in notes) {
      _put(note);
    }
    _put(_end);
    _put(_chain * wordBytes);
    _flush();
  }

  void _put(int word) => _bytes.set64(_reserve(wordBytes), word);

  int _reserve(int size) {
    if (_used + size > _bytes.length) {
      _flush();
      if (size > _bytes.length) _bytes = Bytes.unset(size);
    }
    final at = _used;
    _used += size;
    return at;
  }

  void _flush() {
    if (_used > 0) _write(bufferOf(_bytes).asUint8List(0, _used));
    _used = 0;
  }

  /// The place of the object at [address], or the number of a constant with all
  /// bits inverted.
  int _placeOf(int address) {
    final key = _keyOf(address);
    var at = _entryOf(key);
    final known = loadInt64(at) & (1 << _placeBits) - 1;
    if (known >= _isFixed) return ~(known - _isFixed);
    if (loadInt64(at) != 0) return known * wordBytes;
    if (++_count * 32 > _size * 3) {
      _makeRoom();
      at = _entryOf(key);
    }
    final type = knownClassOf(address);
    final isMade = classes.getInt64(type + shapeStart).isOdd;
    final number = isMade ? constantNumber(valueOf(address)!) : -1;
    if (number >= 0) {
      store64(at, key | _isFixed | number);
      return ~number;
    }
    final place = _end;
    if (classes.getInt64(type + shapeStart) < 0 ||
        place >= _isFixed * wordBytes) {
      throw ArgumentError('There is an object that cannot be written');
    }
    store64(at, key | place >> 3);
    _waiting.add(address);
    _end += _sizeOf(address, type);
    return place;
  }

  int _sizeOf(int address, int type) {
    final layout = layouts + classes.getInt64(type + layoutStart);
    final fixed = loadUint32(layout), stride = _strideOf(layout);
    return stride == 0
        ? fixed
        : aligned(fixed + stride * loadInt64(address + countStart));
  }

  static int _strideOf(int layout) =>
      loadUint32(layout + 8 + 4 * loadUint32(layout + 4));

  void _add(int address) {
    final type = knownClassOf(address), size = _sizeOf(address, type);
    final shape = classes.getInt64(type + shapeStart);
    final note = classes.getInt64(type + noteStart);
    final layout = layouts + classes.getInt64(type + layoutStart);
    final at = _reserve(size);
    _bytes
      ..copy(at, Bytes.at(address, size), 0, size)
      // What the collector knows of the object stays here.
      ..set64(at, loadUint32(address));
    final before = note == isView
        ? (valueOf(address) as TypedData).offsetInBytes
        : 0;
    for (var words = shape & -2; words != 0; words &= words - 1) {
      _borrow(at, trailingZeros(words) * wordBytes, before);
    }
    if (note > 0) {
      if (note != isTable) throw ArgumentError('There are bytes to hand on');
      notes.add(_place + note);
    } else if (note == isAlarm) {
      throw ArgumentError('There is an alarm');
    }
    _follow(at, layout, size);
    _place += size;
  }

  /// Has the references of the copy at [at] lead to others.
  void _follow(int at, int layout, int size) {
    var next = layout + 4;
    for (var k = 0; k < 2; k++) {
      final count = loadUint32(next);
      next += 4;
      for (final end = next + 4 * count; next < end; next += 4) {
        _refer(at, loadUint32(next));
      }
      // The bytes of an element are between those and the weak ones.
      if (k == 0) next += 4;
    }
    if (_strideOf(layout) != wordBytes) return;
    for (var i = loadUint32(layout); i < size; i += wordBytes) {
      _refer(at, i);
    }
  }

  void _refer(int at, int offset) {
    final word = _bytes.getInt64(at + offset);
    final int place;
    if (isAllocated(word)) {
      place = _placeOf(word);
    } else if (word & kindMask == isCopy) {
      place = word - isCopy;
    } else if (word != 0 && word & kindMask == 0) {
      _bytes.set64(at + offset, word - objectLayouts());
      return notes.add(_place + offset + isInProgram);
    } else {
      return;
    }
    if (place < 0) {
      _bytes.set64(at + offset, ~place);
      return notes.add(_place + offset + isConstant);
    }
    _bytes.set64(at + offset, place >> 3 << 32 | _chain);
    _chain = _place + offset >> 3;
  }

  /// As for a message, for the words [offset] bytes into the copy at [at].
  void _borrow(int at, int offset, int before) {
    final here = at + offset, address = _bytes.getInt64(here);
    final length = before + _bytes.getInt64(here + wordBytes);
    final owner = _bytes.getInt64(here + 2 * wordBytes);
    final isOwned = isAllocated(owner);
    if (length == 0 && !isOwned) return;
    final int place;
    if (isOwned && address >= owner && address <= owner + objectSize(owner)) {
      place = _placeOf(owner) + address - owner;
    } else {
      final bytes = _end;
      _waiting
        ..add(~(address - before))
        ..add(length);
      _end += aligned(elementsStart + length);
      _bytes.set64(here + 2 * wordBytes, bytes + isCopy);
      place = bytes + elementsStart + before;
    }
    _bytes.set64(here, place);
    notes.add(_place + offset + isAddress);
  }

  void _addBytes(int address, int length) {
    final size = aligned(elementsStart + length), at = _reserve(size);
    _bytes
      ..set64(at + size - wordBytes, 0)
      ..set64(at, loadUint32(addressOf(bytesSample) - elementsStart))
      ..set64(at + wordBytes, 0)
      ..set64(at + countStart, length)
      ..copy(at + elementsStart, Bytes.at(address, length), 0, length);
    _place += size;
  }
}

/// Numbers in the order in which they came.
final class _Queue() {
  static const _blockSize = 1 << 16;

  /// The first and the last block. Each starts with the address of the next.
  late int _first = needMemory(_blockSize), _last = _first;
  int _next = wordBytes, _end = wordBytes;

  bool get isNotEmpty => _first != _last || _next != _end;

  void add(int number) {
    if (_end == _blockSize) {
      final block = needMemory(_blockSize);
      store64(_last, block);
      _last = block;
      _end = wordBytes;
    }
    store64(_last + _end, number);
    _end += wordBytes;
  }

  int take() {
    if (_next == _blockSize) {
      final old = _first;
      _first = loadInt64(old);
      freeMemory(old);
      _next = wordBytes;
    }
    final number = loadInt64(_first + _next);
    _next += wordBytes;
    return number;
  }

  void leave() {
    while (_first != _last) {
      final old = _first;
      _first = loadInt64(old);
      freeMemory(old);
    }
    freeMemory(_first);
  }
}
