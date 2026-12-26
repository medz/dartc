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
    (null, null, null) => const EqualKeys(),
    (identical, identityHashCode, null) => const IdenticalKeys(),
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

/// Where a key was found: the number of its cell and the index of its entry.
/// For a key that is not in the table, the free cell where it belongs and its
/// hash, made negative. A table that never had a key tells of neither.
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
/// The table has `2^b` cells of 32 bits and at most half as many entries, or no
/// cells if no key was ever added. A cell is zero if it is free. Otherwise its
/// low `b` bits are the index of an entry plus one, and the others those bits of
/// the hash, so that most keys that differ are not compared. The high `b` bits
/// of the hash choose the first cell, and the next cells follow.
///
/// The index of a removed key stays unused until the table is rebuilt.
abstract base class HashTable<K>(final Keying keying) implements Rehashed {
  Bytes? _cells;

  /// `2^b - 1`, the number of the last cell.
  int _mask = 0;

  /// `64 - b`. A shift by `_shift & 63` needs no test of its count.
  int _shift = 0;

  Storage<K> _keys = Storage<K>.empty();

  /// A bit for each index whose key was removed, or null if none was.
  Bytes? _removed;
  int _used = 0;

  /// How many of the indices in use are of removed keys.
  int _gone = 0;

  /// Whether another table may have the same [_keys] and [_cells]. They have no
  /// room for another key, and one is removed only after [enterAgain].
  bool _isShared = false;

  /// Tells an iterator that the keys changed.
  int _changes = 0;

  /// The least room for keys.
  static const _few = 4;

  int get count => _used - _gone;

  /// The number of indices in use, some of which may be of removed keys.
  int get used => _used;

  /// The number of indices that fit before the table is rebuilt.
  int get capacity => _keys.length;

  Storage<K> get keySlots => _keys;

  /// The key at [index], or null if there is none or any key was removed.
  K? keyAt(int index) =>
      isIndex(index, _used) && _removed == null ? _keys[index] : null;

  /// Whether other tables that compare by [EqualKeys] can have these keys.
  bool get lendsKeys =>
      _used == capacity && _removed == null && keying is EqualKeys;

  /// Gives this empty table the keys of [other], which [lendsKeys].
  void shareKeys(HashTable<K> other) {
    _keys = other._keys;
    _cells = other._cells;
    _mask = other._mask;
    _shift = other._shift;
    _used = other._used;
    _isShared = other._isShared = true;
  }

  /// Gives this table the keys of [other] at the same indices and hashes none,
  /// if this one is empty, both compare keys in the same way, so that these
  /// differ here too, and [other] has not much more room than it needs.
  bool copyKeys(HashTable<K> other) {
    final cells = other._cells;
    if (cells == null ||
        _used > 0 ||
        other._removed != null ||
        other.capacity > 4 * other._used ||
        !identical(keying, other.keying)) {
      return false;
    }
    _keys = other.pack(other._keys, other.capacity);
    _cells = Bytes(cells.length)..copy(0, cells, 0, cells.length);
    _mask = other._mask;
    _shift = other._shift;
    _used = other._used;
    _isShared = false;
    _changes++;
    return true;
  }

  /// Replaces what belongs to the keys by [pack] of it.
  void packEntries(int capacity);

  bool isLive(int index) {
    final removed = _removed;
    return removed == null || !_isRemoved(removed, index);
  }

  /// 64 bits, of which the high ones depend on all of [hash].
  static int _spread(int hash) => hash * 0x9e3779b97f4a7c15;

  /// The bits of a hash that a cell holds beside the number of its entry.
  static int _marks(int mask) => 0xffffffff ^ mask;

  /// Looks for [key], which may be of another type than [K] and still equal
  /// one of the keys, as 1.0 does 1. Only where [adds] the key is it a [K]
  /// that gets a place even if the table does not accept it in a query.
  _Place _find(Object? key, {bool adds = false}) {
    final keying = this.keying;
    // The usual keys are hashed and compared here, without a call.
    if (keying is! EqualKeys && !adds && !keying.accepts(key)) return _nowhere;
    if (_cells == null) return _nowhere;
    final hash = _spread(keying is EqualKeys ? key.hashCode : keying.hash(key));
    // Hashing and comparing keys can run code that changes the table.
    final cells = _cells;
    if (cells != null) {
      final mask = _mask;
      var at = hash >>> (_shift & 63);
      var cell = cells.getUint32(at << 2);
      if (cell != 0) {
        final keys = _keys, changes = _changes, mark = hash & _marks(mask);
        do {
          final index = (cell ^ mark) - 1;
          if (isIndex(index, mask) &&
              (keying is EqualKeys
                  ? keys[index] == key
                  : keying.isSame(keys[index], key))) {
            checkChanges(changes);
            return (cell: at, index: index);
          }
          at = at + 1 & mask;
          cell = cells.getUint32(at << 2);
        } while (cell != 0);
        checkChanges(changes);
      }
      return (cell: at, index: hash | 1 << 63);
    }
    return _nowhere;
  }

  /// Adds [key], for which there is only the place [free], and returns its
  /// index.
  int _addNew(K key, _Place free) {
    final index = _used;
    if (index == _keys.length) {
      rare();
      return _addByGrowing(key);
    }
    final used = _used = index + 1;
    _keys[index] = key;
    _cells?.set32(free.cell << 2, free.index & _marks(_mask) | used);
    _changes++;
    return index;
  }

  int _addByGrowing(K key) {
    final index = count;
    // Growing by half the entries or more keeps an insertion constant.
    final keys = _packKeys(4 * _gone < _used ? 2 * _used : _used);
    keys[index] = key;
    _rebuild(keys, index + 1);
    return index;
  }

  /// Makes room in this empty table for [count] keys, at least one, and no
  /// others.
  void fit(int count) => _rebuild(Storage<K>(count), 0);

  /// Makes room for [count] more keys.
  void reserve(int count) {
    if (_used + count > _keys.length) {
      _rebuild(_packKeys(this.count + count), this.count);
    }
  }

  /// The keys without gaps and with room for [least] or more.
  Storage<K> _packKeys(int least) =>
      pack(_keys, least <= _few ? _few : 1 << ((least - 1).bitLength & 63));

  /// Replaces the keys by the first [used] of [keys], which are those of this
  /// table and may be a new one behind them.
  void _rebuild(Storage<K> keys, int used) {
    packEntries(keys.length);
    _keys = keys;
    _removed = null;
    _isShared = false;
    _used = count;
    _gone = 0;
    _changes++;
    // This can fail, and the new key has nothing that belongs to it yet.
    _makeCells(used);
    _used = used;
  }

  @override
  void enterAgain() {
    if (_cells != null) _rebuild(_packKeys(count), count);
  }

  /// Makes the cells for as many keys as there is room for and puts each of the
  /// first [used], all live, in one that is free.
  void _makeCells(int used) {
    final bits = (capacity - 1).bitLength + 1 & 63;
    // To hash a key can run code that changes the table.
    final cells = _cells = Bytes(4 << bits);
    final shift = _shift = 64 - bits, mask = _mask = (1 << bits) - 1;
    final marks = _marks(mask);
    final keys = _keys, changes = _changes;
    for (var i = 0; i < used; i++) {
      final hash = _spread(keying.hash(keys[i]));
      var at = hash >>> (shift & 63);
      while (cells.getUint32(at << 2) != 0) {
        at = at + 1 & mask;
      }
      cells.set32(at << 2, hash & marks | i + 1);
    }
    checkChanges(changes);
  }

  /// The values of [from] at live indices, in a storage of [capacity] values.
  Storage<T> pack<T>(Storage<T> from, int capacity) {
    final to = Storage<T>(capacity);
    if (_used == 0) return to;
    final removed = _removed;
    if (removed == null) return to..copy(0, from, 0, _used);
    var next = 0;
    for (var i = 0; i < _used; i++) {
      if (!_isRemoved(removed, i)) to[next++] = from[i];
    }
    return to;
  }

  /// Removes [key] and returns the index that it had, or -1.
  int removeKey(Object? key) {
    final (:cell, :index) = _find(key);
    if (index < 0) return -1;
    if (_isShared) {
      rare();
      enterAgain();
      return removeKey(key);
    }
    final cells = _cells!;
    _keys.clear(index, index + 1);
    _changes++;
    if (index == _used - 1 &&
        _removed == null &&
        cells.getUint32((cell + 1 & _mask) << 2) == 0) {
      // The table becomes as it was before it had this key.
      cells.set32(cell << 2, 0);
      _used = index;
    } else {
      // No entry has the number zero, and the cell is not free.
      cells.set32(cell << 2, -_mask - 1);
      _mark(index);
    }
    return index;
  }

  void _mark(int index) {
    final removed = _removed ??= Bytes((_keys.length >> 3) + 1);
    final at = index >> 3;
    removed.set8(at, removed.getUint8(at) | 1 << (index & 7));
    _gone++;
  }

  /// Removes the keys whose index satisfies [test].
  void removeIndices(bool Function(int index) test) {
    final changes = _changes;
    final doomed = Bytes((_used >> 3) + 1);
    for (var i = 0; i < _used; i++) {
      if (!isLive(i) || !test(i)) continue;
      doomed.set8(i >> 3, doomed.getUint8(i >> 3) | 1 << (i & 7));
    }
    checkChanges(changes);
    _removeAll(doomed);
  }

  /// Removes the live keys that have a bit in [doomed].
  void _removeAll(Bytes doomed) {
    final before = _gone;
    for (var i = 0; i < _used; i++) {
      if (!_isRemoved(doomed, i)) continue;
      if (_isShared) enterAgain();
      _mark(i);
    }
    if (_gone > before) _rebuild(_packKeys(count), count);
  }

  /// Removes all keys and gives back their memory, unless it is so little that
  /// the next keys can have it.
  void removeAllKeys() {
    if (count == 0 && capacity <= _few) return;
    _used = _gone = 0;
    enterAgain();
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
  }

  void _prepare() {
    if (_cells == null && _used > 0) _makeCells(_used);
  }

  @override
  _Place _find(Object? key, {bool adds = false}) {
    _prepare();
    return super._find(key, adds: adds);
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

  /// The keys from [_next] to this index are all live. Only where keys were
  /// removed is it not the end of all.
  int _end = _table._removed == null ? _table.used : 0;
  T? _current;

  /// Where the current key is.
  int get index => _next - 1;

  @override
  bool moveNext() {
    _table.checkChanges(_changes);
    var index = _next;
    if (index == _end) {
      final removed = _removed;
      if (removed == null) return false;
      rare();
      index = _firstLive(removed, index, _used);
      if (index == _used) return false;
      _end = index + 1;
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
