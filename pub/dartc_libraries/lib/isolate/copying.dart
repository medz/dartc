part of 'internal.dart';

/// What a [_Copier] leaves to the next. The collector would run far more often
/// if each large message made these anew.
Bytes? _leftCopies, _leftPlaces;

/// The most bytes that one leaves.
const _mostLeft = 1 << 20;

/// Copies the objects that [_root] leads to, one after the other, for a heap
/// that does not have them. After the [_isLast] this isolate ends. No object
/// moves meanwhile, so an address tells them apart.
final class _Copier(final Object? _root, final bool _isLast) extends Copies {
  /// The address of each object and one more than its place, in the [_size]
  /// bytes from [_start] on. That is a power of two, with entries for at least
  /// twice the number of objects.
  var _places = _leftPlaces ?? Bytes.unset(1024);
  var _start = 0, _size = 0;
  var _count = 0;

  var _copies = _leftCopies ?? Bytes.unset(0);
  var _end = 0;

  /// The memory of C that has the copies, or 0 if an object does. Many copies
  /// have it, so that a message can take them as they are.
  var _memory = 0;

  /// The place of the last reference in words.
  var _chain = 0;

  /// The objects that lose their bytes to the copies.
  final _givers = <_Transferable>[];

  /// The places of the blocks.
  final _blocks = <int>[];

  this {
    _leftCopies = _leftPlaces = null;
    _takePlaces(512);
  }

  /// Lets the next one have the arrays. Nobody reads the copies any more.
  void leave() {
    if (_copies.length + _places.length > _mostLeft) return;
    _leftCopies = _copies;
    _leftPlaces = _places;
  }

  Bytes get copies => _copies;
  int get length => _end;

  /// Copies all and gives the word for the root.
  int run() {
    holdObjects(1);
    try {
      return _run();
    } catch (_) {
      for (final block in _blocks) {
        freeMemory(_copies.getInt64(block + _Block._memory));
      }
      freeMemory(_memory);
      rethrow;
    } finally {
      holdObjects(-1);
    }
  }

  int _run() {
    final word = wordOf(_root);
    // A number has no address of its own, only the object made for this.
    final object = valueOf(word);
    if (!isAllocated(word)) return word;
    _reserve(objectsStart);
    final root = _placeOf(word) * wordBytes + isCopy;
    for (var at = objectsStart; at < _end;) {
      at = _follow(at);
    }
    _copies
      ..set64(0, _end - objectsStart)
      ..set64(chainStart, _chain * wordBytes);
    for (final note in notes) {
      final at = _reserve(wordBytes);
      _copies.set64(at, note);
    }
    for (final giver in _givers) {
      giver.give();
    }
    // Nothing throws any more, after which this isolate could go on.
    for (final block in _blocks) {
      _Block.fill(addressOf(_copies) + block);
    }
    // The objects had to live until here.
    wordOf(object);
    return root;
  }

  /// Copies what the references of the copy at [at] lead to. Gives its end.
  int _follow(int at) {
    final header = _copies.getInt64(at), layout = layouts + (header >>> 32);
    _copies.set64(at, header & 0xffffffff);
    final count = loadUint32(layout + 4);
    var next = layout + 8;
    for (final end = next + 4 * count; next < end; next += 4) {
      _refer(at + loadUint32(next));
    }
    final stride = loadUint32(next), weak = loadUint32(next + 4);
    next += 8;
    for (final end = next + 4 * weak; next < end; next += 4) {
      _refer(at + loadUint32(next));
    }
    final fixed = loadUint32(layout);
    if (stride == 0) return at + fixed;
    final elements = _copies.getInt64(at + countStart);
    final end = at + aligned(fixed + stride * elements);
    if (stride == wordBytes) {
      _makeRoom(elements);
      for (var place = at + fixed; place < end; place += wordBytes) {
        _refer(place);
      }
    }
    return end;
  }

  /// Lets the reference at [at] lead to a copy.
  void _refer(int at) {
    final word = _copies.getInt64(at);
    final int place;
    if (isAllocated(word)) {
      place = _placeOf(word);
    } else if (word & kindMask == isCopy) {
      place = word - isCopy;
    } else {
      return;
    }
    if (place < 0) {
      _copies.set64(at, ~place);
      return notes.add(at - objectsStart + isConstant);
    }
    _copies.set64(at, place >> 3 << 32 | _chain);
    _chain = at - objectsStart >> 3;
  }

  /// The place of the copy of the object at [address], or the number of a
  /// constant with all bits inverted.
  int _placeOf(int address) {
    final at = _entryOf(address), known = _places.getInt64(at + 8);
    return known != 0 ? known - 1 : _enter(at, address);
  }

  /// Copies the object at [address], for which [at] is the free entry.
  int _enter(int at, int address) {
    at = _entryFor(at, address);
    final type = knownClassOf(address);
    final isMade = classes.getInt64(type + shapeStart).isOdd;
    final number = isMade ? constantNumber(valueOf(address)!) : -1;
    final place = number < 0 ? _end - objectsStart : ~number;
    _places
      ..set64(at, address)
      ..set64(at + 8, place + 1);
    if (number < 0) _add(address, type);
    return place;
  }

  void _add(int address, int type) {
    final shape = classes.getInt64(type + shapeStart),
        offset = classes.getInt64(type + layoutStart),
        layout = layouts + offset,
        // The next object can have the place of the class.
        note = classes.getInt64(
          type + noteStart,
        );
    if (shape < 0) {
      throw ArgumentError.value(
        // The type of the object itself may have no name in this program.
        _root,
        'message',
        'An object that it leads to cannot be sent',
      );
    }
    final fixed = loadUint32(layout);
    final stride = loadUint32(layout + 8 + 4 * loadUint32(layout + 4));
    final int at;
    if (stride == 0) {
      at = _reserve(fixed);
      for (var i = wordBytes; i < fixed; i += wordBytes) {
        _copies.set64(at + i, loadInt64(address + i));
      }
    } else {
      // The hash of a text also takes the zeros that end its last word.
      final size = aligned(fixed + stride * loadInt64(address + countStart));
      at = _reserve(size);
      _copies.copy(at, Bytes.at(address, size), 0, size);
    }
    // What the collector knows of the object stays here. Until its references
    // are followed the copy tells where its layout is.
    _copies.set64(at, loadUint32(address) | offset << 32);
    final before = note == isView
        ? (valueOf(address) as TypedData).offsetInBytes
        : 0;
    for (var words = shape & -2; words != 0; words &= words - 1) {
      _borrow(at + trailingZeros(words) * wordBytes, before);
    }
    if (note == 0 || note == isView) return;
    if (note == isAlarm) {
      // It is set only here, so its links, the first three fields, stay here.
      for (var i = 1; i <= 3; i++) {
        _copies.set64(at + i * wordBytes, 0);
      }
      return;
    }
    notes.add(at - objectsStart + note);
    if (valueOf(address) case final _Transferable giver) {
      _givers.add(giver..check());
      // What frees the bytes stays here too. It is the last of the fields.
      _copies.set64(at + fixed - wordBytes, 0);
    }
  }

  /// The three words at [at] are an address, a length and the object that has
  /// the bytes. The address becomes a place in its copy. Bytes that are in no
  /// object get one, with the [before] bytes that lie ahead of the address.
  void _borrow(int at, int before) {
    final address = _copies.getInt64(at);
    final length = before + _copies.getInt64(at + wordBytes);
    final owner = _copies.getInt64(at + 2 * wordBytes);
    final isOwned = isAllocated(owner);
    if (length == 0 && !isOwned) return;
    final int place;
    if (isOwned && address >= owner && address <= owner + objectSize(owner)) {
      if (_isLast && objectSize(owner) >= _Block._least) {
        final block = _blockOf(owner);
        _copies
          ..set64(at, address - owner)
          ..set64(at + 2 * wordBytes, block + isCopy);
        return notes.add(at - objectsStart + isInBlock);
      }
      place = _placeOf(owner) + address - owner;
    } else {
      final bytes = _addBytes(address - before, length);
      _copies.set64(at + 2 * wordBytes, bytes + isCopy);
      place = bytes + elementsStart + before;
    }
    _copies.set64(at, place);
    notes.add(at - objectsStart + isAddress);
  }

  /// The place of what tells of the block for the array at [address].
  int _blockOf(int address) {
    var at = _entryOf(address);
    final known = _places.getInt64(at + 8);
    if (known != 0) return known - 1;
    at = _entryFor(at, address);
    final place = _addBytes(address, _Block._bytes);
    _places
      ..set64(at, address)
      ..set64(at + 8, place + 1);
    _Block.make(addressOf(_copies) + objectsStart + place, address);
    _blocks.add(place + objectsStart);
    notes.add(place + isBlock);
    return place;
  }

  int _addBytes(int address, int length) {
    final at = _reserve(elementsStart + length);
    final tag = loadUint32(addressOf(bytesSample) - elementsStart);
    _copies
      ..set64(at, tag | loadUint32(layouts + 4 * tag) << 32)
      ..set64(at + wordBytes, 0)
      ..set64(at + countStart, length)
      ..copy(at + elementsStart, Bytes.at(address, length), 0, length);
    return at - objectsStart;
  }

  int _reserve(int bytes) {
    final at = _end;
    _end = aligned(at + bytes);
    if (_end > _copies.length) {
      final least = 2 * _copies.length + 256;
      final size = _end > least ? _end : least, before = _memory;
      final memory = _memory = size > _mostLeft ? needMemory(size) : 0;
      _copies = (memory == 0 ? Bytes.unset(size) : Bytes.at(memory, size))
        ..copy(0, _copies, 0, at);
      freeMemory(before);
    }
    return at;
  }

  /// The free entry at [at] for [address], or another if there have to be more.
  int _entryFor(int at, int address) {
    if (++_count * 32 <= _size) return at;
    _makeRoom(0);
    return _entryOf(address);
  }

  /// The entry of [address], or a free one for it.
  int _entryOf(int address) {
    final last = _size - 16;
    for (
      var at = (address * 0x9e3779b97f4a7c15 >>> 32) * 16 & last;
      ;
      at = at + 16 & last
    ) {
      final other = _places.getInt64(_start + at);
      if (other == address || other == 0) return _start + at;
    }
  }

  /// Lets [more] objects have entries.
  void _makeRoom(int more) {
    final least = (_count + more) * 32;
    if (least <= _size) return;
    final old = _places, first = _start, past = _start + _size;
    var size = _size;
    while (size < least) {
      size *= 2;
    }
    _start = past;
    _takePlaces(size);
    for (var i = first; i < past; i += 16) {
      final address = old.getInt64(i);
      if (address == 0) continue;
      final at = _entryOf(address);
      _places
        ..set64(at, address)
        ..set64(at + 8, old.getInt64(i + 8));
    }
  }

  /// Makes [size] bytes for entries, after those that are in use if they fit.
  void _takePlaces(int size) {
    _size = size;
    if (_start + size > _places.length) {
      _start = 0;
      _places = Bytes.unset(2 * size);
    }
    _places.fill(_start, _start + size, 0);
  }
}

/// Makes objects of the [length] bytes of copies at [address] and gives the one
/// for [root].
Object? restore(int address, int length, int root) {
  if (root & kindMask != isCopy) return valueOf(root);
  final size = loadInt64(address), objects = address + objectsStart;
  final notes = objects + size, end = address + length;
  // Nothing may collect while a reference is only a place.
  final others = _prepare(objects, notes, end);
  if (root < 0) return constantAt(~(root >> 3));
  final memory = Bytes.unset(size);
  final start = addressOf(memory) - elementsStart;
  Bytes.at(start, size).copy(0, Bytes.at(objects, size), 0, size);
  for (var at = loadInt64(address + chainStart); at != 0;) {
    final word = loadInt64(start + at);
    store64(start + at, start + (word >>> 32) * wordBytes);
    at = (word & 0xffffffff) * wordBytes;
  }
  final result = valueOf(start);
  var count = 0;
  for (var note = notes; note < end; note += wordBytes) {
    final word = loadInt64(note), kind = word & kindMask;
    final place = start + word - kind;
    switch (kind) {
      case isAddress:
        store64(place, start + loadInt64(place));
      case isInProgram:
        store64(place, objectLayouts() + loadInt64(place));
      case isConstant:
        store64(place, wordOf(constantAt(loadInt64(place))));
      case isBlock:
        _Block.open(place, wordOf(others[count++]));
      case isInBlock:
        final array = _Block.arrayOf(loadInt64(place + 2 * wordBytes));
        store64(place, array + loadInt64(place));
        store64(place + 2 * wordBytes, array);
      default:
        others[count++] = valueOf(place);
    }
  }
  for (var i = 0; i < count; i++) {
    final other = others[i];
    if (other is Rehashed) other.enterAgain();
    if (other is _Transferable) other.take();
  }
  return result;
}

/// Makes the constants that the notes from [first] to [end] tell of, and gives
/// room for those of [objects] that need more than their copy, with the arrays
/// of the blocks.
Storage<Object?> _prepare(int objects, int first, int end) {
  var count = 0;
  for (var note = first; note < end; note += wordBytes) {
    final word = loadInt64(note), kind = word & kindMask;
    if (kind == isConstant) {
      constantAt(loadInt64(objects + word - kind));
    } else if (kind > isInBlock && kind != isInProgram) {
      count++;
    }
  }
  final others = Storage<Object?>(count);
  count = 0;
  for (var note = first; note < end; note += wordBytes) {
    final word = loadInt64(note), kind = word & kindMask;
    if (kind == isBlock) {
      others[count] = _Block.arrayFor(objects + word - kind);
    }
    if (kind > isInBlock && kind != isInProgram) count++;
  }
  return others;
}
