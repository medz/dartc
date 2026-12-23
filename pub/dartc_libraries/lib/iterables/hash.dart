part of 'iterables.dart';

/// How a hash table compares its keys.
abstract interface class Keying() {
  int hash(Object? key);
  bool isSame(Object? stored, Object? key);

  /// Whether a key of any type can be in the table at all.
  bool accepts(Object? key);
}

/// By `==` and `hashCode` of the keys.
final class const EqualKeys() implements Keying {
  @override
  int hash(Object? key) => key.hashCode;
  @override
  bool isSame(Object? stored, Object? key) => stored == key;
  @override
  bool accepts(Object? key) => true;
}

final class const IdenticalKeys() implements Keying {
  @override
  int hash(Object? key) => identityHashCode(key);
  @override
  bool isSame(Object? stored, Object? key) => identical(stored, key);
  @override
  bool accepts(Object? key) => true;
}

/// By the functions of a program, each of which has a default.
final class CustomKeys<K>(
  final bool Function(K a, K b)? _equals,
  final int Function(K key)? _hashCode,
  final bool Function(Object? key)? _isValidKey,
) implements Keying {
  static Keying choose<K>(
    bool Function(K a, K b)? equals,
    int Function(K key)? hashCode,
    bool Function(Object? key)? isValidKey,
  ) => switch ((equals, hashCode, isValidKey)) {
    (null, null, null) => EqualKeys(),
    (identical, identityHashCode, null) => IdenticalKeys(),
    _ => CustomKeys<K>(equals, hashCode, isValidKey),
  };

  @override
  int hash(Object? key) =>
      _hashCode == null ? key.hashCode : _hashCode(key as K);
  @override
  bool isSame(Object? stored, Object? key) =>
      _equals == null ? stored == key : _equals(stored as K, key as K);
  @override
  bool accepts(Object? key) =>
      key is K && (_isValidKey == null || _isValidKey(key));
}

/// The cells of every table without entries: two that are free.
final _noCells = Bytes(8);

/// Where a key was found: the offset of its cell and the index of its entry.
/// For a key that is not in the table, the free cell where it belongs and its
/// hash, made negative.
typedef _Place = ({int cell, int index});

const _nowhere = (cell: -1, index: -1);

/// A table whose copy in another isolate has keys with other hash codes.
abstract interface class Rehashed() {
  /// Finds a new place for each key.
  void enterAgain();
}

/// Keys in the order in which they were added, and a table of cells that finds
/// them. A subclass keeps what belongs to a key at the same index.
///
/// The table has `2^b` cells of 32 bits and at most half as many entries. A
/// cell is zero if it is free. Otherwise its low `b` bits are the index of an
/// entry plus one, and the others those bits of the hash, so that most keys
/// that differ are not compared. The high `b` bits of the hash choose the
/// first cell, and the next cells follow.
///
/// The index of a removed key stays unused until the table is rebuilt.
abstract base class HashTable<K>(final Keying keying) implements Rehashed {
  Bytes _cells = _noCells;

  /// `64 - b`. A shift by `_shift & 63` needs no test of its count.
  int _shift = 63;

  Storage<K> _keys = Storage<K>.empty();

  /// A bit for each index whose key was removed, or null if none was.
  Bytes? _removed;
  int _used = 0;
  int _length = 0;

  /// Tells an iterator that the keys changed.
  int _changes = 0;

  int get count => _length;

  /// The number of indices in use, some of which may be of removed keys.
  int get used => _used;

  /// The number of indices that fit before the table is rebuilt.
  int get capacity => _keys.length;

  Storage<K> get keySlots => _keys;

  /// Replaces what belongs to the keys by [pack] of it.
  void packEntries(int capacity);

  bool isLive(int index) {
    final removed = _removed;
    return removed == null || !_isRemoved(removed, index);
  }

  /// 64 bits, of which the high ones depend on all of [hash].
  static int _spread(int hash) => hash * 0x9e3779b97f4a7c15;

  /// What the cell of an entry holds beside its number, for cells whose last
  /// index is [mask].
  static int _markOf(int hash, int mask) => hash & (0xffffffff ^ mask);

  _Place _find(K key) {
    final hash = _spread(keying.hash(key));
    // Comparing keys can run code that changes the table.
    final cells = _cells, last = cells.length - 4;
    var at = hash >>> (_shift & 63) << 2;
    var cell = cells.getUint32(at);
    if (cell != 0) {
      final keys = _keys, changes = _changes;
      final mask = last >>> 2, mark = _markOf(hash, mask);
      do {
        final index = (cell ^ mark) - 1;
        if (isIndex(index, mask) && keying.isSame(keys[index], key)) {
          checkChanges(changes);
          return (cell: at, index: index);
        }
        at = at + 4 & last;
        cell = cells.getUint32(at);
      } while (cell != 0);
      checkChanges(changes);
    }
    return (cell: at, index: hash | 1 << 63);
  }

  /// As [_find] for a key that is not a [K] but may equal one, as 1.0 does.
  _Place _findOther(Object? key) {
    if (keying is! EqualKeys) return _nowhere;
    final hash = _spread(key.hashCode);
    final cells = _cells, keys = _keys, changes = _changes;
    final last = cells.length - 4, mask = last >>> 2;
    final mark = _markOf(hash, mask);
    for (var at = hash >>> (_shift & 63) << 2; ; at = at + 4 & last) {
      final cell = cells.getUint32(at);
      if (cell == 0) return _nowhere;
      final index = (cell ^ mark) - 1;
      if (isIndex(index, mask) && keys[index] == key) {
        checkChanges(changes);
        return (cell: at, index: index);
      }
    }
  }

  _Place _findAny(Object? key) => key is K
      ? keying.accepts(key)
            ? _find(key)
            : _nowhere
      : _findOther(key);

  /// The index of [key], or a negative number.
  int indexOfAny(Object? key) => _findAny(key).index;

  /// Adds [key], for which there is only the place [free], and returns its
  /// index.
  int _addNew(K key, _Place free) {
    var place = free;
    if (_used == _keys.length) {
      rare();
      // Growing by half the entries or more keeps an insertion constant.
      _rebuild(4 * _length > 3 * _used ? 2 * _used : _used);
      place = _find(key);
    }
    final index = _used++;
    _keys[index] = key;
    _length++;
    _changes++;
    final cells = _cells, mask = (cells.length >>> 2) - 1;
    cells.set32(place.cell, _markOf(place.index, mask) | _used);
    return index;
  }

  /// Makes room for [count] more keys.
  void reserve(int count) {
    if (_used + count > _keys.length) _rebuild(_length + count);
  }

  /// Closes the gaps of removed keys and makes room for [least] or more.
  void _rebuild(int least) {
    final capacity = least <= 4 ? 4 : 1 << ((least - 1).bitLength & 63);
    packEntries(capacity);
    _keys = pack(_keys, capacity);
    _removed = null;
    _used = _length;
    _changes++;
    _makeCells(capacity);
  }

  @override
  void enterAgain() {
    if (_shift < 63) _rebuild(_length);
  }

  /// Makes the cells for [capacity] entries, a power of two, and puts each
  /// entry in the first that is free.
  void _makeCells(int capacity) {
    // To hash a key can run code that changes the table.
    final cells = _cells = Bytes(8 * capacity);
    final shift = _shift = 64 - capacity.bitLength;
    final keys = _keys, used = _used, changes = _changes;
    final last = cells.length - 4;
    for (var i = 0; i < used; i++) {
      final hash = _spread(keying.hash(keys[i]));
      var at = hash >>> (shift & 63) << 2;
      while (cells.getUint32(at) != 0) {
        at = at + 4 & last;
      }
      cells.set32(at, _markOf(hash, last >>> 2) | i + 1);
    }
    checkChanges(changes);
  }

  /// The values of [from] at live indices, in a storage of [capacity] values.
  Storage<T> pack<T>(Storage<T> from, int capacity) {
    final to = Storage<T>(capacity);
    if (_removed == null) return to..copy(0, from, 0, _used);
    var next = 0;
    for (var i = 0; i < _used; i++) {
      if (isLive(i)) to[next++] = from[i];
    }
    return to;
  }

  /// Removes [key] and returns the index that it had, or -1.
  int removeKey(Object? key) {
    final (:cell, :index) = _findAny(key);
    if (index < 0) return -1;
    // No entry has the number zero, and the cell is not free.
    _cells.set32(cell, -(_cells.length >> 2));
    _mark(index);
    return index;
  }

  void _mark(int index) {
    final removed = _removed ??= Bytes((_keys.length >> 3) + 1);
    final at = index >> 3;
    removed.set8(at, removed.getUint8(at) | 1 << (index & 7));
    _keys.clear(index, index + 1);
    _length--;
    _changes++;
  }

  /// Removes the keys whose index satisfies [test].
  void removeIndices(bool Function(int index) test) {
    final before = _length;
    final changes = _changes;
    final doomed = Bytes((_used >> 3) + 1);
    for (var i = 0; i < _used; i++) {
      if (!isLive(i) || !test(i)) continue;
      doomed.set8(i >> 3, doomed.getUint8(i >> 3) | 1 << (i & 7));
    }
    checkChanges(changes);
    for (var i = 0; i < _used; i++) {
      if (_isRemoved(doomed, i)) _mark(i);
    }
    if (_length < before) _rebuild(_length);
  }

  void clear() {
    if (_used == 0) return;
    packEntries(0);
    _cells = _noCells;
    _shift = 63;
    _keys = Storage<K>.empty();
    _removed = null;
    _used = 0;
    _length = 0;
    _changes++;
  }

  int get changes => _changes;

  void checkChanges(int changes) {
    if (changes != _changes) throwChanged(this);
  }
}

/// A table whose keys were there before it. Its cells are made when a key is
/// looked up first, so a constant needs none.
base mixin LazyTable<K> on HashTable<K> {
  void adopt(Storage<K> keys, int length) {
    _keys = keys;
    _used = length;
    _length = length;
  }

  void _prepare() {
    if (_shift == 63 && _used > 0) {
      _makeCells(1 << ((_used - 1 | 1).bitLength & 63));
    }
  }

  @override
  _Place _find(K key) {
    _prepare();
    return super._find(key);
  }

  @override
  _Place _findOther(Object? key) {
    _prepare();
    return super._findOther(key);
  }
}

/// Goes through the values that [_slots] has for the keys of a table. Each step
/// fails if the keys changed, so what the table said of them still holds.
final class HashIterator<T>(
  final HashTable<Object?> _table,
  final Storage<T> _slots,
) implements Iterator<T> {
  final int _changes = _table.changes, _used = _table.used;
  final Bytes? _removed = _table._removed;
  int _next = 0;
  T? _current;

  /// Where the current key is.
  int get index => _next - 1;

  @override
  bool moveNext() {
    _table.checkChanges(_changes);
    final removed = _removed;
    var index = _next;
    if (removed != null) {
      rare();
      index = _firstLive(removed, index, _used);
    }
    if (index >= _used) {
      _current = null;
      return false;
    }
    _next = index + 1;
    _current = _slots[index];
    return true;
  }

  @override
  T get current => _current as T;
}

bool _isRemoved(Bytes removed, int index) =>
    removed.getUint8(index >> 3) >> (index & 7) & 1 != 0;

/// The first index from [index] on whose key was not removed, or [end].
int _firstLive(Bytes removed, int index, int end) {
  while (index < end && _isRemoved(removed, index)) {
    index++;
  }
  return index;
}
