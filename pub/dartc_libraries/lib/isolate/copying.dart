part of 'internal.dart';

// The layout of an object: the class in the low half of the first word, then a
// word for each field. An array has a count in its third word and then its
// elements.
const _countStart = 16;
const _elementsStart = 24;
const _wordBytes = 8;

// The copies of a message start with the bytes of the objects and the place of
// the last reference, or 0. The objects follow, then the notes. Places are
// offsets from the first object. A reference has the place that it leads to in
// its upper half and the reference before it in its lower one, in words.
const _chainStart = 8;
const _objectsStart = 16;

/// The word for a root that is the first object. A constant that each isolate
/// makes for itself has its number, all bits inverted, in place of the 0. No
/// other word that a reference can be ends in these three bits.
const _isCopy = 4;
const _kindMask = 7;

// What a note says of the place that it has with one of these.

/// The address there is a place.
const _isAddress = 1;

/// The reference there is to the constant with this number.
const _isConstant = 2;

/// The address there is an offset in the array of the [_Block] that the
/// reference two words on leads to.
const _isInBlock = 3;

// The objects that these tell of need more than their copy.

/// A table there has entries for the hash codes of the other isolate.
const _isTable = 4;

/// The object there has the bytes of a [_Transferable].
const _isTransferable = 5;

/// A [_Block] is there.
const _isBlock = 6;

/// The address there, of something that the program itself has, is an offset
/// from that of its [objectLayouts]. Only snapshots have these, as the program
/// can be elsewhere when it reads one.
const _isInProgram = 7;

/// Instead of a note: the object is an [Alarm].
const _isAlarm = -1;

/// Instead of a note: the object is a [TypedData], whose address is that of its
/// first element.
const _isView = -2;

int _aligned(int bytes) => (bytes + 7) & -8;

// What is the same for all objects of a class takes one of a few places by its
// tag: one more than that, its [messageShape], the offset of its layout, and the
// note for its objects or 0. A layout has the bytes without elements, how many
// references follow and their offsets, the bytes of an element or 0, and how
// many weak references follow and their offsets, each in half a word. Elements
// of a word are references.
const _classCount = 32;
const _classBytes = 32;
const _shapeStart = 8;
const _layoutStart = 16;
const _noteStart = 24;
final _knownClasses = Bytes(_classCount * _classBytes);

/// The classes of objects and where each object has its copy.
abstract base class _PlaceTable() {
  final _classes = _knownClasses;
  final _layouts = objectLayouts();

  /// The address of each object and one more than its place, in the [_size]
  /// bytes from [_start] on. That is a power of two, with entries for at least
  /// twice the number of objects.
  var _places = _leftPlaces ?? Bytes.unset(1024);
  var _start = 0, _size = 0;
  var _count = 0;

  final _notes = <int>[];

  /// Finds the class of the object at [address].
  int _classOf(int address) {
    final tag = loadUint32(address), at = tag % _classCount * _classBytes;
    if (_classes.getInt64(at) != tag + 1) _learn(at, tag, valueOf(address));
    return at;
  }

  void _learn(int at, int tag, Object? object) {
    _classes
      ..set64(at, tag + 1)
      ..set64(at + _shapeStart, messageShape(tag))
      ..set64(at + _layoutStart, loadUint32(_layouts + 4 * tag))
      ..set64(at + _noteStart, switch (object) {
        Rehashed() => _isTable,
        _Transferable() => _isTransferable,
        Alarm() => _isAlarm,
        TypedData() => _isView,
        _ => 0,
      });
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

/// What a [_Copier] leaves to the next. The collector would run far more often
/// if each large message made these anew.
Bytes? _leftCopies, _leftPlaces;

/// The most bytes that one leaves.
const _mostLeft = 1 << 20;

/// Copies the objects that [_root] leads to, one after the other, for a heap
/// that does not have them. After the [_isLast] this isolate ends. No object
/// moves meanwhile, so an address tells them apart.
final class _Copier(final Object? _root, final bool _isLast)
    extends _PlaceTable {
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
    _reserve(_objectsStart);
    final root = _placeOf(word) * _wordBytes + _isCopy;
    for (var at = _objectsStart; at < _end;) {
      at = _follow(at);
    }
    _copies
      ..set64(0, _end - _objectsStart)
      ..set64(_chainStart, _chain * _wordBytes);
    for (final note in _notes) {
      final at = _reserve(_wordBytes);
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
    final header = _copies.getInt64(at), layout = _layouts + (header >>> 32);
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
    final elements = _copies.getInt64(at + _countStart);
    final end = at + _aligned(fixed + stride * elements);
    if (stride == _wordBytes) {
      _makeRoom(elements);
      for (var place = at + fixed; place < end; place += _wordBytes) {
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
    } else if (word & _kindMask == _isCopy) {
      place = word - _isCopy;
    } else {
      return;
    }
    if (place < 0) {
      _copies.set64(at, ~place);
      return _notes.add(at - _objectsStart + _isConstant);
    }
    _copies.set64(at, place >> 3 << 32 | _chain);
    _chain = at - _objectsStart >> 3;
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
    final type = _classOf(address);
    final isMade = _classes.getInt64(type + _shapeStart).isOdd;
    final number = isMade ? constantNumber(valueOf(address)!) : -1;
    final place = number < 0 ? _end - _objectsStart : ~number;
    _places
      ..set64(at, address)
      ..set64(at + 8, place + 1);
    if (number < 0) _add(address, type);
    return place;
  }

  void _add(int address, int type) {
    final shape = _classes.getInt64(type + _shapeStart),
        offset = _classes.getInt64(type + _layoutStart),
        layout = _layouts + offset,
        // The next object can have the place of the class.
        note = _classes.getInt64(
          type + _noteStart,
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
      for (var i = _wordBytes; i < fixed; i += _wordBytes) {
        _copies.set64(at + i, loadInt64(address + i));
      }
    } else {
      // The hash of a text also takes the zeros that end its last word.
      final size = _aligned(fixed + stride * loadInt64(address + _countStart));
      at = _reserve(size);
      _copies.copy(at, Bytes.at(address, size), 0, size);
    }
    // What the collector knows of the object stays here. Until its references
    // are followed the copy tells where its layout is.
    _copies.set64(at, loadUint32(address) | offset << 32);
    final before = note == _isView
        ? (valueOf(address) as TypedData).offsetInBytes
        : 0;
    for (var words = shape & -2; words != 0; words &= words - 1) {
      _borrow(at + trailingZeros(words) * _wordBytes, before);
    }
    if (note == 0 || note == _isView) return;
    if (note == _isAlarm) {
      // It is set only here, so its links, the first three fields, stay here.
      for (var i = 1; i <= 3; i++) {
        _copies.set64(at + i * _wordBytes, 0);
      }
      return;
    }
    _notes.add(at - _objectsStart + note);
    if (valueOf(address) case final _Transferable giver) {
      _givers.add(giver..check());
      // What frees the bytes stays here too. It is the last of the fields.
      _copies.set64(at + fixed - _wordBytes, 0);
    }
  }

  /// The three words at [at] are an address, a length and the object that has
  /// the bytes. The address becomes a place in its copy. Bytes that are in no
  /// object get one, with the [before] bytes that lie ahead of the address.
  void _borrow(int at, int before) {
    final address = _copies.getInt64(at);
    final length = before + _copies.getInt64(at + _wordBytes);
    final owner = _copies.getInt64(at + 2 * _wordBytes);
    final isOwned = isAllocated(owner);
    if (length == 0 && !isOwned) return;
    final int place;
    if (isOwned && address >= owner && address <= owner + objectSize(owner)) {
      if (_isLast && objectSize(owner) >= _Block._least) {
        final block = _blockOf(owner);
        _copies
          ..set64(at, address - owner)
          ..set64(at + 2 * _wordBytes, block + _isCopy);
        return _notes.add(at - _objectsStart + _isInBlock);
      }
      place = _placeOf(owner) + address - owner;
    } else {
      final bytes = _addBytes(address - before, length);
      _copies.set64(at + 2 * _wordBytes, bytes + _isCopy);
      place = bytes + _elementsStart + before;
    }
    _copies.set64(at, place);
    _notes.add(at - _objectsStart + _isAddress);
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
    _Block.make(addressOf(_copies) + _objectsStart + place, address);
    _blocks.add(place + _objectsStart);
    _notes.add(place + _isBlock);
    return place;
  }

  int _addBytes(int address, int length) {
    final at = _reserve(_elementsStart + length);
    final tag = loadUint32(addressOf(_sample) - _elementsStart);
    _copies
      ..set64(at, tag | loadUint32(_layouts + 4 * tag) << 32)
      ..set64(at + _wordBytes, 0)
      ..set64(at + _countStart, length)
      ..copy(at + _elementsStart, Bytes.at(address, length), 0, length);
    return at - _objectsStart;
  }

  static final _sample = Bytes(8);

  int _reserve(int bytes) {
    final at = _end;
    _end = _aligned(at + bytes);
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
}

/// Makes objects of the [length] bytes of copies at [address] and gives the one
/// for [root].
Object? _restore(int address, int length, int root) {
  if (root & _kindMask != _isCopy) return valueOf(root);
  final size = loadInt64(address), objects = address + _objectsStart;
  final notes = objects + size, end = address + length;
  // Nothing may collect while a reference is only a place.
  final others = _prepare(objects, notes, end);
  if (root < 0) return constantAt(~(root >> 3));
  final memory = Bytes.unset(size);
  final start = addressOf(memory) - _elementsStart;
  Bytes.at(start, size).copy(0, Bytes.at(objects, size), 0, size);
  for (var at = loadInt64(address + _chainStart); at != 0;) {
    final word = loadInt64(start + at);
    store64(start + at, start + (word >>> 32) * _wordBytes);
    at = (word & 0xffffffff) * _wordBytes;
  }
  final result = valueOf(start);
  var count = 0;
  for (var note = notes; note < end; note += _wordBytes) {
    final word = loadInt64(note), kind = word & _kindMask;
    final place = start + word - kind;
    switch (kind) {
      case _isAddress:
        store64(place, start + loadInt64(place));
      case _isInProgram:
        store64(place, objectLayouts() + loadInt64(place));
      case _isConstant:
        store64(place, wordOf(constantAt(loadInt64(place))));
      case _isBlock:
        _Block.open(place, wordOf(others[count++]));
      case _isInBlock:
        final array = _Block.arrayOf(loadInt64(place + 2 * _wordBytes));
        store64(place, array + loadInt64(place));
        store64(place + 2 * _wordBytes, array);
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
  for (var note = first; note < end; note += _wordBytes) {
    final word = loadInt64(note), kind = word & _kindMask;
    if (kind == _isConstant) {
      constantAt(loadInt64(objects + word - kind));
    } else if (kind > _isInBlock && kind != _isInProgram) {
      count++;
    }
  }
  final others = Storage<Object?>(count);
  count = 0;
  for (var note = first; note < end; note += _wordBytes) {
    final word = loadInt64(note), kind = word & _kindMask;
    if (kind == _isBlock) {
      others[count] = _Block.arrayFor(objects + word - kind);
    }
    if (kind > _isInBlock && kind != _isInProgram) count++;
  }
  return others;
}
