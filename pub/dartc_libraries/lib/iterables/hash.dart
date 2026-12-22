part of 'iterables.dart';

/// How a hash table compares its keys.
abstract interface class Keying<K>() {
  int hash(K key);
  bool isSame(K stored, K key);

  /// Whether a key that may not be a [K] can be in the table at all.
  bool accepts(Object? key);
}

/// By `==` and `hashCode` of the keys.
final class const EqualKeys<K>() implements Keying<K> {
  @override
  int hash(K key) => key.hashCode;
  @override
  bool isSame(K stored, K key) => stored == key;
  @override
  bool accepts(Object? key) => true;
}

final class const IdenticalKeys<K>() implements Keying<K> {
  @override
  int hash(K key) => identityHashCode(key);
  @override
  bool isSame(K stored, K key) => identical(stored, key);
  @override
  bool accepts(Object? key) => key is K;
}

/// By the functions of a program, each of which has a default.
final class CustomKeys<K>(
  final bool Function(K a, K b)? _equals,
  final int Function(K key)? _hashCode,
  final bool Function(Object? key)? _isValidKey,
) implements Keying<K> {
  static Keying<K> choose<K>(
    bool Function(K a, K b)? equals,
    int Function(K key)? hashCode,
    bool Function(Object? key)? isValidKey,
  ) => switch ((equals, hashCode, isValidKey)) {
    (null, null, null) => EqualKeys<K>(),
    (identical, identityHashCode, null) => IdenticalKeys<K>(),
    _ => CustomKeys<K>(equals, hashCode, isValidKey),
  };

  @override
  int hash(K key) => _hashCode == null ? key.hashCode : _hashCode(key);
  @override
  bool isSame(K stored, K key) =>
      _equals == null ? stored == key : _equals(stored, key);
  @override
  bool accepts(Object? key) =>
      key is K && (_isValidKey == null || _isValidKey(key));
}

/// The cells of every table without entries: one that is free.
final _noCells = Bytes(4);

/// Keys in the order in which they were added, and a table of cells that finds
/// them. A subclass keeps what belongs to a key at the same index.
///
/// The table has `2^b` cells of 32 bits and at most half as many entries. A
/// cell is zero if it is free. Otherwise its low `b` bits are the index of an
/// entry plus one, and the others the low bits of the hash, so that most keys
/// that differ are not compared. The high `b` bits of the hash choose the
/// first cell, and the next cells follow.
///
/// The index of a removed key stays unused until the table is rebuilt.
abstract base class HashTable<K>(final Keying<K> keying) {
  Bytes _cells = _noCells;

  /// `32 - b`. A shift by `_shift & 63` needs no test of its count.
  int _shift = 32;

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
    return removed == null ||
        removed.getUint8(index >> 3) >> (index & 7) & 1 == 0;
  }

  /// 32 bits that all depend on [hash].
  static int _spread(int hash) => hash * 0x9e3779b97f4a7c15 >>> 32;

  /// The offset of the cell of [key], or -1.
  int cellOf(K key) {
    final hash = _spread(keying.hash(key));
    final cells = _cells;
    final last = cells.length - 4;
    final mark = hash << (32 - _shift & 63) & 0xffffffff;
    for (var at = hash >>> (_shift & 63) << 2; ; at = at + 4 & last) {
      final cell = cells.getUint32(at);
      if (cell == 0) return -1;
      final index = (cell ^ mark) - 1;
      if (index >= 0 &&
          index < last >>> 2 &&
          keying.isSame(_keys[index], key)) {
        return at;
      }
    }
  }

  /// As [cellOf] for a key that is not a [K] but may equal one, as 1.0 does.
  int _cellOfOther(Object? key) {
    if (keying is! EqualKeys<K>) return -1;
    final hash = _spread(key.hashCode);
    final last = _cells.length - 4;
    final mark = hash << (32 - _shift & 63) & 0xffffffff;
    for (var at = hash >>> (_shift & 63) << 2; ; at = at + 4 & last) {
      final cell = _cells.getUint32(at);
      if (cell == 0) return -1;
      final index = (cell ^ mark) - 1;
      if (index >= 0 && index < last >>> 2 && _keys[index] == key) {
        return at;
      }
    }
  }

  int _indexAt(int cell) =>
      (_cells.getUint32(cell) & (_cells.length >> 2) - 1) - 1;

  /// The index of [key], or -1.
  int indexOf(K key) {
    final cell = cellOf(key);
    return cell < 0 ? -1 : _indexAt(cell);
  }

  int _cellOfAny(Object? key) => key is K
      ? keying.accepts(key)
            ? cellOf(key)
            : -1
      : _cellOfOther(key);

  /// As [indexOf] for a key of any type.
  int indexOfAny(Object? key) {
    final cell = _cellOfAny(key);
    return cell < 0 ? -1 : _indexAt(cell);
  }

  /// Adds [key], which is not in the table, and returns its index.
  int addNew(K key) {
    if (_used == _keys.length) {
      // Growing by half the entries or more keeps an insertion constant.
      _rebuild(4 * _length > 3 * _used ? 2 * _used : _used);
    }
    final index = _used++;
    _keys[index] = key;
    _length++;
    _changes++;
    _enter(key, _used);
    return index;
  }

  /// Puts the entry [number], counted from one, in the first free cell.
  void _enter(K key, int number) {
    final hash = _spread(keying.hash(key));
    final cells = _cells;
    final last = cells.length - 4;
    var at = hash >>> (_shift & 63) << 2;
    while (cells.getUint32(at) != 0) {
      at = at + 4 & last;
    }
    cells.set32(at, hash << (32 - _shift & 63) & 0xffffffff | number);
  }

  /// Makes room for [count] more keys.
  void reserve(int count) {
    if (_used + count > _keys.length) _rebuild(_length + count);
  }

  /// Closes the gaps of removed keys and makes room for [least] or more.
  void _rebuild(int least) {
    final bits = least <= 4 ? 3 : (least - 1).bitLength + 1;
    final capacity = 1 << bits - 1;
    packEntries(capacity);
    _keys = pack(_keys, capacity);
    _removed = null;
    _used = _length;
    _changes++;
    _makeCells(bits);
  }

  /// Finds a new cell for each key, for keys that have other hash codes now.
  void enterAgain() {
    if (_shift < 32) _rebuild(_length);
  }

  void _makeCells(int bits) {
    _cells = Bytes(4 << bits);
    _shift = 32 - bits;
    for (var i = 0; i < _used; i++) {
      _enter(_keys[i], i + 1);
    }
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
    final at = _cellOfAny(key);
    if (at < 0) return -1;
    final index = _indexAt(at);
    // No entry has the number zero, and the cell is not free.
    _cells.set32(at, -(_cells.length >> 2));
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
      if (doomed.getUint8(i >> 3) >> (i & 7) & 1 != 0) _mark(i);
    }
    if (_length < before) _rebuild(_length);
  }

  void clear() {
    if (_used == 0) return;
    packEntries(0);
    _cells = _noCells;
    _shift = 32;
    _keys = Storage<K>.empty();
    _removed = null;
    _used = 0;
    _length = 0;
    _changes++;
  }

  int get changes => _changes;

  void checkChanges(int changes) {
    if (changes != _changes) throw ConcurrentModificationError(this);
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
    if (_shift == 32 && _used > 0) _makeCells((_used - 1).bitLength + 1);
  }

  @override
  int cellOf(K key) {
    _prepare();
    return super.cellOf(key);
  }

  @override
  int _cellOfOther(Object? key) {
    _prepare();
    return super._cellOfOther(key);
  }
}

/// Goes through the values that [_slots] has for the keys of a table.
final class HashIterator<T>(
  final HashTable<Object?> _table,
  final Storage<T> _slots,
) implements Iterator<T> {
  final int _changes = _table.changes;
  int _next = 0;
  T? _current;

  @override
  bool moveNext() {
    _table.checkChanges(_changes);
    while (_next < _table.used) {
      final index = _next++;
      if (_table.isLive(index)) {
        _current = _slots[index];
        return true;
      }
    }
    _current = null;
    return false;
  }

  @override
  T get current => _current as T;
}
