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

  /// With cells, `2^b - 1`, the number of the last one.
  int _mask = 0;

  /// With cells, `64 - b`. A shift by `_code & 63` needs no test of its count.
  /// Without them, a byte for each of up to [_most] keys: the high bits of its
  /// hash, or zero where no key is. Beside either, the bit [_shared].
  int _code = 0;

  Storage<K> _keys = Storage<K>.empty();

  /// What tells the indices of removed keys, or null if none was.
  _Removed? _removed;
  int _used = 0;

  /// Shared [_keys] and [_cells] must not be changed in place.
  static const _shared = 1 << 32;

  /// Tells an iterator that the keys changed.
  int _changes = 0;

  /// The least room for keys.
  static const _few = 4;

  /// The most room for keys without cells.
  static const _most = 4;

  /// Whether a table with room for [capacity] keys has no cells. All such keys
  /// are objects, so that no other kind has code for this of its own.
  bool _isSmall(int capacity) => holdsObjects<K>() && capacity <= _most;

  /// Whether the keys have cells, or bytes in [_code].
  bool get _isEntered =>
      _cells != null || holdsObjects<K>() && _code & _shared - 1 != 0;

  int get count => _used - (_removed?.count ?? 0);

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
    _code = other._code |= _shared;
    _mask = other._mask;
    _used = other._used;
  }

  /// Gives this table the keys of [other] at the same indices and hashes none,
  /// if this one is empty, both compare keys in the same way, so that these
  /// differ here too, and [other] has not much more room than it needs.
  bool copyKeys(HashTable<K> other) {
    final cells = other._cells;
    if (!other._isEntered ||
        _used > 0 ||
        other._removed != null ||
        other.capacity > 4 * other._used ||
        !identical(keying, other.keying)) {
      return false;
    }
    _keys = other.pack(other._keys, other.capacity);
    _cells = cells == null
        ? null
        : (Bytes(cells.length)..copy(0, cells, 0, cells.length));
    _code = other._code & ~_shared;
    _mask = other._mask;
    _used = other._used;
    _changes++;
    return true;
  }

  /// Replaces what belongs to the keys by [pack] of it.
  void packEntries(int capacity);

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
    if (_cells == null && (!holdsObjects<K>() || capacity == 0)) {
      return _nowhere;
    }
    final hash = _spread(keying is EqualKeys ? key.hashCode : keying.hash(key));
    // Hashing and comparing keys can run code that changes the table.
    final cells = _cells;
    if (cells != null) {
      final mask = _mask, shift = _code & 63;
      var at = hash >>> shift;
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
    if (!holdsObjects<K>()) return _nowhere;
    const ones = 0x01010101;
    final free = hash | 1 << 63, differ = _code ^ (free >>> 56) * ones;
    // The highest bit of each byte that is the same, and perhaps of one behind it.
    var same = differ - ones & ~differ & 0x80 * ones;
    if (same != 0) {
      final keys = _keys, changes = _changes;
      do {
        // The byte of the lowest of these bits, found by a multiplication.
        final index = (same & -same) * 0x00010203 >>> 31 & 3;
        if (keying is EqualKeys
            ? keys[index] == key
            : keying.isSame(keys[index], key)) {
          checkChanges(changes);
          return (cell: 0, index: index);
        }
        same &= same - 1;
      } while (same != 0);
      checkChanges(changes);
    }
    return (cell: 0, index: free);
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
    final cells = _cells;
    if (holdsObjects<K>() && cells == null) {
      _code |= free.index >>> 56 << (index << 3 & 63);
    } else if (cells != null) {
      final marks = _marks(_mask);
      cells.set32(free.cell << 2, free.index & marks | used);
    }
    _changes++;
    return index;
  }

  int _addByGrowing(K key) {
    final index = count;
    // Growing by half the entries or more keeps an insertion constant.
    final keys = _packKeys(4 * (_used - index) < _used ? 2 * _used : _used);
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
  void _rebuild(Storage<K> keys, int used, {bool again = false}) {
    packEntries(keys.length);
    var first = 0;
    final removed = _removed;
    if (removed != null) {
      _used -= removed.count;
      _removed = null;
      _code = 0;
    } else if (again || !_isSmall(keys.length) || _cells != null) {
      _code = 0;
    } else {
      // The bytes of the keys that stay are here already.
      _code &= ~_shared;
      first = _used;
    }
    _keys = keys;
    _changes++;
    // This can fail, and the new key has nothing that belongs to it yet.
    _makeCells(first, used);
    _used = used;
  }

  @override
  void enterAgain() {
    if (_isEntered) {
      _rebuild(_packKeys(count), count, again: true);
    }
  }

  /// Makes the cells for as many keys as there is room for and puts each of the
  /// first [used], all live, in one that is free.
  void _makeCells(int first, int used) {
    if (_isSmall(capacity)) {
      _cells = null;
      final keys = _keys, changes = _changes;
      for (var i = first; i < used; i++) {
        final hash = _spread(keying.hash(keys[i])) | 1 << 63;
        checkChanges(changes);
        _code |= hash >>> 56 << (i << 3 & 63);
      }
      return;
    }
    final bits = (capacity - 1).bitLength + 1 & 63;
    // To hash a key can run code that changes the table.
    final cells = _cells = Bytes(4 << bits);
    final shift = 64 - bits, mask = _mask = (1 << bits) - 1;
    _code = _code & _shared | shift;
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
    if (_code & _shared != 0) {
      rare();
      enterAgain();
      return removeKey(key);
    }
    final cells = _cells;
    _keys.clear(index, index + 1);
    _changes++;
    var isLast = index == _used - 1 && _removed == null;
    if (holdsObjects<K>() && cells == null) {
      _code &= ~(0xff << (index << 3 & 63));
    } else if (cells != null) {
      final mask = _mask;
      isLast = isLast && cells.getUint32((cell + 1 & mask) << 2) == 0;
      // No entry has the number zero, and the cell of another key is not free.
      cells.set32(cell << 2, isLast ? 0 : -mask - 1);
    }
    if (isLast) {
      // The table becomes as it was before it had this key.
      _used = index;
    } else {
      _mark(index);
    }
    return index;
  }

  void _mark(int index) =>
      (_removed ??= _Removed((_keys.length >> 3) + 1)).add(index);

  /// Removes the keys whose index satisfies [test].
  void removeIndices(bool Function(int index) test) {
    final changes = _changes, doomed = _Removed((_used + 7) >> 3);
    var last = -1;
    for (var i = 0; i < _used; i++) {
      if ((_removed == null || !_isRemoved(_removed!, i)) && test(i)) {
        last = i;
        doomed.add(i);
      }
      checkChanges(changes);
    }
    if (last >= 0) _removeAll(doomed, last);
  }

  void _removeAll(_Removed doomed, int last) {
    do {
      if (_isRemoved(doomed, last)) _mark(last);
    } while (--last >= 0);
    _rebuild(_packKeys(count), count);
  }

  /// Removes all keys and gives back their memory, unless it is so little that
  /// the next keys can have it.
  void removeAllKeys() {
    if (count == 0 && capacity <= _few) return;
    _used = 0;
    _removed = null;
    _rebuild(_packKeys(0), 0, again: true);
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
    if (!_isEntered && _used > 0) _makeCells(0, _used);
  }

  @override
  _Place _find(Object? key, {bool adds = false}) {
    if (_cells == null && _code & HashTable._shared - 1 == 0) _prepare();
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
  final _Removed? _removed = _table._removed;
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

/// The indices of removed keys, of which each has a bit, and how many they are.
final class _Removed(int bytes) {
  final Bytes bits = Bytes(bytes);
  int count = 0;

  void add(int index) {
    final at = index >> 3;
    bits.set8(at, bits.getUint8(at) | 1 << (index & 7));
    count++;
  }
}

bool _isRemoved(_Removed removed, int index) =>
    removed.bits.getUint8(index >> 3) >> (index & 7) & 1 != 0;

/// The first index from [index] on whose key was not removed, or [end].
int _firstLive(_Removed removed, int index, int end) {
  while (index < end && _isRemoved(removed, index)) {
    index++;
  }
  return index;
}
