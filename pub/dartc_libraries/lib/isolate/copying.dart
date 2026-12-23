part of 'internal.dart';

// The layout of an object: the class in the low half of the first word, then a
// word for each field. An array has a count in its third word and then its
// elements.
const _countStart = 16;
const _elementsStart = 24;
const _wordBytes = 8;

// A reference in a copy is the address of a constant that every isolate has at
// the same place, or the offset of a copy plus this. A constant that each makes
// for itself has its number, all bits inverted, in place of the offset. No other
// word that a reference can be ends in these three bits.
const _isCopy = 4;
const _kindMask = 7;

int _aligned(int bytes) => (bytes + 7) & -8;

/// Copies the objects that [_root] leads to, one after the other, for a heap
/// that does not have them. The collector never moves an object, so an address
/// tells them apart.
final class _Copier(final Object? _root) {
  var _copies = Bytes(256);
  var _end = 0;

  /// The address of each object and the word for its copy. The size is a power
  /// of two, at least twice the number of objects.
  var _places = Bytes(32 * 16);
  var _count = 0;

  /// The objects that lose their bytes to the copies.
  final _givers = <_Transferable>[];

  /// What the last object asked of [messageShape] was.
  var _tag = -1;
  var _shape = 0;

  Bytes get copies => _copies;
  int get length => _end;

  /// Copies all and gives the word for the root.
  int run() {
    final word = wordOf(_root);
    // A number has no address of its own, only the object made for this.
    final object = valueOf(word);
    final root = _wordFor(word);
    for (var at = 0; at < _end;) {
      _follow(at);
      at += _aligned(objectSize(addressOf(_copies) + at));
    }
    for (final giver in _givers) {
      giver.give();
    }
    // The objects had to live until here.
    wordOf(object);
    return root;
  }

  int _shapeOf(int tag) {
    if (tag == _tag) return _shape;
    _tag = tag;
    return _shape = messageShape(tag);
  }

  /// Copies what the references of the copy at [at] lead to.
  void _follow(int at) {
    for (var words = _shapeOf(_copies.getUint32(at)) & -2; words != 0;) {
      final word = trailingZeros(words);
      words &= words - 1;
      _followBytes(at + word * _wordBytes);
    }
    final count = edgeCount(addressOf(_copies) + at);
    for (var i = 0; i < count; i++) {
      final place = at + edgeOffset(addressOf(_copies) + at, i);
      final word = _wordFor(_copies.getInt64(place));
      _copies.set64(place, word);
    }
  }

  /// The three words at [at] are an address, a length and the object that has
  /// the bytes. The address becomes an offset in it. Bytes that are in no object
  /// get one.
  void _followBytes(int at) {
    final address = _copies.getInt64(at);
    final length = _copies.getInt64(at + _wordBytes);
    final owner = _copies.getInt64(at + 2 * _wordBytes);
    if (length == 0 && !isAllocated(owner)) return;
    if (isAllocated(owner) &&
        address >= owner &&
        address <= owner + objectSize(owner)) {
      _copies.set64(at, address - owner);
      return;
    }
    final word = _addBytes(address, length);
    _copies
      ..set64(at, _elementsStart)
      ..set64(at + 2 * _wordBytes, word);
  }

  int _addBytes(int address, int length) {
    final at = _reserve(_elementsStart + length);
    final sample = addressOf(_sample) - _elementsStart;
    _copies
      ..set64(at, loadUint32(sample))
      ..set64(at + _countStart, length)
      ..copy(at + _elementsStart, Bytes.at(address, length), 0, length);
    return at + _isCopy;
  }

  static final _sample = Bytes(8);

  /// The word for a reference to what [word] refers to.
  int _wordFor(int word) {
    if (!isAllocated(word)) return word;
    var at = _placeOf(word);
    final known = _places.getInt64(at + 8);
    if (known != 0) return known;
    if (2 * ++_count > _places.length ~/ 16) {
      _spread();
      at = _placeOf(word);
    }
    final isMade = _shapeOf(loadUint32(word)).isOdd;
    final number = isMade ? constantNumber(valueOf(word)!) : -1;
    final copy = (number < 0 ? _add(word) : ~number * 8) + _isCopy;
    _places
      ..set64(at, word)
      ..set64(at + 8, copy);
    return copy;
  }

  int _add(int address) {
    final tag = loadUint32(address);
    if (_shapeOf(tag) < 0) {
      throw ArgumentError.value(
        // The type of the object itself may have no name in this program.
        _root,
        'message',
        'An object that it leads to cannot be sent',
      );
    }
    final size = objectSize(address);
    final at = _reserve(size);
    _copies.copy(at, Bytes.at(address, size), 0, size);
    final object = valueOf(address);
    if (object is _Transferable) {
      object.check();
      _givers.add(object);
      // What frees the bytes stays here. It is the last of the fields.
      _copies.set64(at + size - _wordBytes, 0);
    }
    return at;
  }

  /// The place of [address], or a free one for it.
  int _placeOf(int address) {
    final last = _places.length - 16;
    for (
      var at = (address * 0x9e3779b97f4a7c15 >>> 32) * 16 & last;
      ;
      at = at + 16 & last
    ) {
      final other = _places.getInt64(at);
      if (other == address || other == 0) return at;
    }
  }

  void _spread() {
    final old = _places;
    _places = Bytes(2 * old.length);
    for (var i = 0; i < old.length; i += 16) {
      final address = old.getInt64(i);
      if (address == 0) continue;
      _places
        ..set64(_placeOf(address), address)
        ..set64(_placeOf(address) + 8, old.getInt64(i + 8));
    }
  }

  int _reserve(int bytes) {
    final at = _end;
    _end = _aligned(at + bytes);
    if (_end > _copies.length) {
      final least = 2 * _copies.length;
      _copies = Bytes(_end > least ? _aligned(_end) : least)
        ..copy(0, _copies, 0, at);
    }
    return at;
  }
}

/// Makes objects of the [length] bytes of copies at [address], which it
/// changes, and gives the one for [root].
Object? _restore(int address, int length, int root) {
  // Keeps the objects until others refer to them.
  final objects = <Object>[];
  for (var at = address; at < address + length;) {
    final size = _aligned(objectSize(at));
    final object = copyObject(at, size);
    objects.add(object);
    store64(at, wordOf(object));
    at += size;
  }
  int restored(int word) {
    if (word & _kindMask != _isCopy) return word;
    return word < 0
        ? wordOf(constantAt(~(word >> 3)))
        : loadInt64(address + word - _isCopy);
  }

  var at = address;
  for (final object in objects) {
    final to = loadInt64(at);
    for (var words = messageShape(loadUint32(to)) & -2; words != 0;) {
      final slot = trailingZeros(words) * _wordBytes;
      words &= words - 1;
      final owner = loadInt64(at + slot + 2 * _wordBytes);
      if (owner & _kindMask != _isCopy) continue;
      store64(to + slot, restored(owner) + loadInt64(at + slot));
    }
    final count = edgeCount(to);
    for (var i = 0; i < count; i++) {
      final offset = edgeOffset(to, i);
      store64(to + offset, restored(loadInt64(at + offset)));
    }
    rememberEdges(object);
    at += _aligned(objectSize(to));
  }
  final result = valueOf(restored(root));
  for (final object in objects) {
    if (object is HashTable<Object?>) object.enterAgain();
    if (object is _Transferable) object.take();
  }
  return result;
}
