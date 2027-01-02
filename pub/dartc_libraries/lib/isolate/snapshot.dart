part of 'internal.dart';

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
  final memory = needMemory(length + _objectsStart);
  try {
    final end = memory + _objectsStart + length;
    readInto(
      bufferOf(.at(memory + _objectsStart, length)).asUint8List(0, length),
    );
    final size = end - 2 * _wordBytes;
    store64(memory, loadInt64(size));
    store64(memory + _chainStart, loadInt64(size + _wordBytes));
    return _restore(memory, length + _objectsStart - 2 * _wordBytes, _isCopy);
  } finally {
    freeMemory(memory);
  }
}

/// Copies objects in the order in which others first lead to them. A place is
/// known long before the copy is made.
final class _Snapshot(final void Function(Uint8List) _write)
    extends _PlaceTable {
  static const _least = 1 << 20;

  /// The addresses of the objects that have a place. Bytes that are in no object
  /// have theirs, all bits inverted, and then their number.
  final _waiting = <int>[];

  /// The place behind all that have one, and that of what is copied now.
  int _end = 0, _place = 0;

  /// The bytes that are not written yet.
  var _bytes = Bytes.unset(2 * _least);
  int _used = 0;

  /// The place of the last reference in words.
  int _chain = 0;

  this {
    _takePlaces(512);
  }

  /// Where the table is now and where it was. The collector would free the old
  /// one late, and there is little memory.
  int _table = 0, _oldTable = 0;

  @override
  void _takePlaces(int size) {
    freeMemory(_oldTable);
    _oldTable = _table;
    _table = needMemory(size);
    _size = size;
    _start = 0;
    _places = Bytes.at(_table, size)..fill(0, size, 0);
  }

  @override
  int _entryFor(int at, int address) {
    final entry = super._entryFor(at, address);
    freeMemory(_oldTable);
    _oldTable = 0;
    return entry;
  }

  void leave() {
    freeMemory(_oldTable);
    freeMemory(_table);
  }

  void run(Object root) {
    _placeOf(wordOf(root));
    for (var i = 0; i < _waiting.length; i++) {
      final address = _waiting[i];
      address < 0 ? _addBytes(~address, _waiting[++i]) : _add(address);
    }
    for (final note in _notes) {
      _put(note);
    }
    _put(_end);
    _put(_chain * _wordBytes);
    _flush();
  }

  void _put(int word) => _bytes.set64(_reserve(_wordBytes), word);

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
    var at = _entryOf(address);
    final known = _places.getInt64(at + 8);
    if (known != 0) return known - 1;
    at = _entryFor(at, address);
    final type = _classOf(address);
    final isMade = _classes.getInt64(type + _shapeStart).isOdd;
    final number = isMade ? constantNumber(valueOf(address)!) : -1;
    final place = number < 0 ? _end : ~number;
    _places
      ..set64(at, address)
      ..set64(at + 8, place + 1);
    if (number >= 0) return place;
    if (_classes.getInt64(type + _shapeStart) < 0) {
      throw ArgumentError('There is an object that cannot be written');
    }
    _waiting.add(address);
    _end += _sizeOf(address, type);
    return place;
  }

  int _sizeOf(int address, int type) {
    final layout = _layouts + _classes.getInt64(type + _layoutStart);
    final fixed = loadUint32(layout), stride = _strideOf(layout);
    return stride == 0
        ? fixed
        : _aligned(fixed + stride * loadInt64(address + _countStart));
  }

  static int _strideOf(int layout) =>
      loadUint32(layout + 8 + 4 * loadUint32(layout + 4));

  void _add(int address) {
    final type = _classOf(address), size = _sizeOf(address, type);
    final shape = _classes.getInt64(type + _shapeStart);
    final note = _classes.getInt64(type + _noteStart);
    final layout = _layouts + _classes.getInt64(type + _layoutStart);
    final at = _reserve(size);
    _bytes
      ..copy(at, Bytes.at(address, size), 0, size)
      // What the collector knows of the object stays here.
      ..set64(at, loadUint32(address));
    final before = note == _isView
        ? (valueOf(address) as TypedData).offsetInBytes
        : 0;
    for (var words = shape & -2; words != 0; words &= words - 1) {
      _borrow(at, trailingZeros(words) * _wordBytes, before);
    }
    if (note > 0) {
      if (note != _isTable) throw ArgumentError('There are bytes to hand on');
      _notes.add(_place + note);
    } else if (note == _isAlarm) {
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
    if (_strideOf(layout) != _wordBytes) return;
    for (var i = loadUint32(layout); i < size; i += _wordBytes) {
      _refer(at, i);
    }
  }

  void _refer(int at, int offset) {
    final word = _bytes.getInt64(at + offset);
    final int place;
    if (isAllocated(word)) {
      place = _placeOf(word);
    } else if (word & _kindMask == _isCopy) {
      place = word - _isCopy;
    } else if (word != 0 && word & _kindMask == 0) {
      _bytes.set64(at + offset, word - objectLayouts());
      return _notes.add(_place + offset + _isInProgram);
    } else {
      return;
    }
    if (place < 0) {
      _bytes.set64(at + offset, ~place);
      return _notes.add(_place + offset + _isConstant);
    }
    _bytes.set64(at + offset, place >> 3 << 32 | _chain);
    _chain = _place + offset >> 3;
  }

  /// As that of [_Copier], for the words [offset] bytes into the copy at [at].
  void _borrow(int at, int offset, int before) {
    final here = at + offset, address = _bytes.getInt64(here);
    final length = before + _bytes.getInt64(here + _wordBytes);
    final owner = _bytes.getInt64(here + 2 * _wordBytes);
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
      _end += _aligned(_elementsStart + length);
      _bytes.set64(here + 2 * _wordBytes, bytes + _isCopy);
      place = bytes + _elementsStart + before;
    }
    _bytes.set64(here, place);
    _notes.add(_place + offset + _isAddress);
  }

  void _addBytes(int address, int length) {
    final size = _aligned(_elementsStart + length), at = _reserve(size);
    _bytes
      ..set64(at + size - _wordBytes, 0)
      ..set64(at, loadUint32(addressOf(_Copier._sample) - _elementsStart))
      ..set64(at + _wordBytes, 0)
      ..set64(at + _countStart, length)
      ..copy(at + _elementsStart, Bytes.at(address, length), 0, length);
    _place += size;
  }
}
