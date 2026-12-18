import 'dart:_heap/machine.dart' show isSame;
import 'dart:_heap/objects.dart' show loadReference, storeReference;
import 'dart:_internal' show patch, unsafeCast;

@patch
abstract class _LinkedHashBase {
  Uint32List? _ownIndex;

  @patch
  Uint32List get _index => _ownIndex!;
  @patch
  void set _index(Uint32List value) {
    _ownIndex = value;
  }

  @patch
  int _hashMask = 0;
  @patch
  List _data = _uninitializedData;
  @patch
  int _usedData = 0;
  @patch
  int _deletedKeys = 0;
}

/// The indexes of constant maps and sets, which never change themselves.
final List<Uint32List?> _indexes = [];

@patch
abstract class _LinkedHashImmutableBase {
  // The slot for a compiled constant. Maps built at run time keep -1.
  int _place = -1;

  @patch
  List get _data => super._data;

  @patch
  Uint32List? get _indexNullable {
    if (_place < 0) return _ownIndex;
    return _place < _indexes.length ? _indexes[_place] : null;
  }

  @patch
  void set _index(Uint32List value) {
    if (_place < 0) {
      super._index = value;
      return;
    }
    while (_indexes.length <= _place) {
      _indexes.add(null);
    }
    _indexes[_place] = value;
  }
}

@patch
mixin _OperatorEqualsAndCanonicalHashCode {
  @patch
  static int get cidSymbol => -1;

  // Keys of constant maps that have another are equal only to themselves.
  @patch
  int _hashCode(Object? e) => e.hashCode;
}

final Uint32List _noIndex = Uint32List(_HashBase._UNINITIALIZED_INDEX_SIZE);
final List _noData = List.filled(0, null);

@patch
Uint32List get _uninitializedIndex => _noIndex;

@patch
List get _uninitializedData => _noData;

@patch
@pragma('dartc:role', 'constantMap')
final class _ConstMap<K, V> {
  /// Has the keys and values of [map].
  _ConstMap._of(Map<K, V> map) {
    final data = List<Object?>.filled(map.length * 2, null);
    var at = 0;
    map.forEach((key, value) {
      data[at++] = key;
      data[at++] = value;
    });
    // As the maps do it when they make their index.
    final size = at <= 8 ? 8 : 1 << (at - 1).bitLength;
    _data = data;
    _usedData = at;
    _hashMask = (1 << (32 - (size.bitLength - 2))) - 1;
    // The first lookup builds the index.
    _ownIndex = null;
  }
}

@patch
_ConstMap<K, V> createConstMapFromMapOfDeeplyImmutables<K, V>(Map<K, V> map) =>
    _ConstMap._of(map);

/// Makes [object], copied from another isolate, work here if it is a map or a
/// set, whose index depends on where its keys are.
void adoptCopy(Object object) {
  if (object is _LinkedHashImmutableBase) {
    // Constants are shared rather than copied, so this has its own index,
    // which the first lookup makes again.
    object._ownIndex = null;
  } else if (object is _HashBase) {
    final _HashBase map = object;
    map._hashMask = 0;
    map._regenerateIndex();
  }
}

@patch
mixin _HashBase {
  // The data is a list, which is identical to nothing else.
  @patch
  static bool _isDeleted(List data, Object? keyOrValue) =>
      isSame(keyOrValue, data);

  /// Gives the entry [entry], whose key has [fullHash], a place in an index
  /// that has no key equal to that one.
  void _placeNew(int fullHash, int entry) {
    final index = _index;
    final size = index.length, sizeMask = size - 1;
    var i = _HashBase._firstProbe(fullHash, sizeMask);
    while (index[i] != _HashBase._UNUSED_PAIR) {
      i = _HashBase._nextProbe(i, sizeMask);
    }
    index[i] = _HashBase._hashPattern(fullHash, _hashMask, size) | entry;
  }
}

// The keys of the old data are different, and already of the type of the keys,
// as their values are of that of values. They only need places.

/// A map of the keys and values that alternate in the raw array [values] from
/// [start] to [end], as [createMapFromKeyValueListUnsafe] makes from a list.
/// It saves copying them into a list first.
Map<K, V> createMapFromValueRange<K, V>(Object values, int start, int end) =>
    DefaultMap<K, V>().._populateRange(values, start, end);

@patch
mixin _LinkedHashMapMixin<K, V> {
  /// [_populateUnsafe] for the pairs of a raw array from [start] to [end].
  void _populateRange(Object values, int start, int end) {
    var size = _roundUpToPowerOfTwo(end - start);
    if (size < _HashBase._INITIAL_INDEX_SIZE) {
      size = _HashBase._INITIAL_INDEX_SIZE;
    }
    _index = Uint32List(size);
    _hashMask = _HashBase._indexSizeToHashMask(size);
    _data = List.filled(size, null);
    _usedData = 0;
    _deletedKeys = 0;
    for (var i = start; i < end; i += 2) {
      final key = unsafeCast<K>(loadReference(values, i));
      _set(key, unsafeCast<V>(loadReference(values, i + 1)), _hashCode(key));
    }
  }

  @patch
  Object? _getValueOrData(Object? key) {
    final index = _index, data = _data;
    final int size = index.length;
    final int sizeMask = size - 1;
    final int maxEntries = size >> 1;
    final int fullHash = _hashCode(key);
    final int hashPattern = _HashBase._hashPattern(fullHash, _hashMask, size);
    int i = _HashBase._firstProbe(fullHash, sizeMask);
    int pair = index[i];
    while (pair != _HashBase._UNUSED_PAIR) {
      if (pair != _HashBase._DELETED_PAIR) {
        final int entry = hashPattern ^ pair;
        if (entry < maxEntries) {
          final int d = entry << 1;
          if (_equals(loadReference(data, d), key)) {
            return loadReference(data, d + 1);
          }
        }
      }
      i = _HashBase._nextProbe(i, sizeMask);
      pair = index[i];
    }
    return data;
  }

  @patch
  void _set(K key, V value, int fullHash) {
    final int size = _index.length;
    final int hashPattern = _HashBase._hashPattern(fullHash, _hashMask, size);
    final int d = _findValueOrInsertPoint(
      key,
      fullHash,
      hashPattern,
      size,
      _index,
    );
    if (d > 0) {
      storeReference(_data, d, value);
    } else {
      _insert(key, value, fullHash, hashPattern, -d);
    }
  }

  @patch
  void _insert(K key, V value, int fullHash, int hashPattern, int i) {
    if (_usedData == _data.length) {
      _rehash();
      _set(key, value, fullHash);
    } else {
      final int index = _usedData >> 1;
      _index[i] = hashPattern | index;
      storeReference(_data, _usedData++, key);
      storeReference(_data, _usedData++, value);
    }
  }

  @patch
  int _findValueOrInsertPoint(
    K key,
    int fullHash,
    int hashPattern,
    int size,
    Uint32List index,
  ) {
    final data = _data;
    final int sizeMask = size - 1;
    final int maxEntries = size >> 1;
    int i = _HashBase._firstProbe(fullHash, sizeMask);
    int firstDeleted = -1;
    int pair = index[i];
    while (pair != _HashBase._UNUSED_PAIR) {
      if (pair == _HashBase._DELETED_PAIR) {
        if (firstDeleted < 0) {
          firstDeleted = i;
        }
      } else {
        final int entry = hashPattern ^ pair;
        if (entry < maxEntries) {
          final int d = entry << 1;
          if (_equals(loadReference(data, d), key)) {
            return d + 1;
          }
        }
      }
      i = _HashBase._nextProbe(i, sizeMask);
      pair = index[i];
    }
    return firstDeleted >= 0 ? -firstDeleted : -i;
  }

  @patch
  void _init(int size, int hashMask, List? oldData, int oldUsed) {
    if (size < _HashBase._INITIAL_INDEX_SIZE) {
      size = _HashBase._INITIAL_INDEX_SIZE;
      hashMask = _HashBase._indexSizeToHashMask(size);
    }
    _index = Uint32List(size);
    _hashMask = hashMask;
    final data = List<Object?>.filled(size, null);
    _data = data;
    _deletedKeys = 0;
    var used = 0;
    if (oldData != null) {
      for (var i = 0; i < oldUsed; i += 2) {
        final key = oldData[i];
        if (_HashBase._isDeleted(oldData, key)) continue;
        _placeNew(_hashCode(key), used >> 1);
        data[used++] = key;
        data[used++] = oldData[i + 1];
      }
    }
    _usedData = used;
  }
}

@patch
mixin _LinkedHashSetMixin<E> {
  @patch
  bool _add(E key, int fullHash) {
    final data = _data, index = _index;
    final int size = index.length;
    final int sizeMask = size - 1;
    final int maxEntries = size >> 1;
    final int hashPattern = _HashBase._hashPattern(fullHash, _hashMask, size);
    int i = _HashBase._firstProbe(fullHash, sizeMask);
    int firstDeleted = -1;
    int pair = index[i];
    while (pair != _HashBase._UNUSED_PAIR) {
      if (pair == _HashBase._DELETED_PAIR) {
        if (firstDeleted < 0) {
          firstDeleted = i;
        }
      } else {
        final int d = hashPattern ^ pair;
        if (d < maxEntries && _equals(loadReference(data, d), key)) {
          return false;
        }
      }
      i = _HashBase._nextProbe(i, sizeMask);
      pair = index[i];
    }
    if (_usedData == data.length) {
      _rehash();
      _add(key, fullHash);
    } else {
      final int insertionPoint = (firstDeleted >= 0) ? firstDeleted : i;
      index[insertionPoint] = hashPattern | _usedData;
      storeReference(data, _usedData++, key);
    }
    return true;
  }

  @patch
  Object? _getKeyOrData(Object? key) {
    final data = _data, index = _index;
    final int size = index.length;
    final int sizeMask = size - 1;
    final int maxEntries = size >> 1;
    final int fullHash = _hashCode(key);
    final int hashPattern = _HashBase._hashPattern(fullHash, _hashMask, size);
    int i = _HashBase._firstProbe(fullHash, sizeMask);
    int pair = index[i];
    while (pair != _HashBase._UNUSED_PAIR) {
      if (pair != _HashBase._DELETED_PAIR) {
        final int d = hashPattern ^ pair;
        if (d < maxEntries) {
          final existing = loadReference(data, d);
          // The existing key, not the one asked for.
          if (_equals(existing, key)) return existing;
        }
      }
      i = _HashBase._nextProbe(i, sizeMask);
      pair = index[i];
    }
    return data;
  }

  @patch
  void _init(int size, int hashMask, List? oldData, int oldUsed) {
    if (size < _HashBase._INITIAL_INDEX_SIZE) {
      size = _HashBase._INITIAL_INDEX_SIZE;
      hashMask = _HashBase._indexSizeToHashMask(size);
    }
    _index = Uint32List(size);
    _hashMask = hashMask;
    final data = List<Object?>.filled(size >> 1, null);
    _data = data;
    _deletedKeys = 0;
    var used = 0;
    if (oldData != null) {
      for (var i = 0; i < oldUsed; i++) {
        final key = oldData[i];
        if (_HashBase._isDeleted(oldData, key)) continue;
        _placeNew(_hashCode(key), used);
        data[used++] = key;
      }
    }
    _usedData = used;
  }
}

@patch
class _CompactIterator<E> {
  @patch
  bool moveNext() {
    final data = _data;
    if (_table._isModifiedSince(data, _checkSum)) {
      throw ConcurrentModificationError(_table);
    }
    do {
      _offset += _step;
    } while (_offset < _len &&
        _HashBase._isDeleted(data, loadReference(data, _offset)));
    if (_offset < _len) {
      _current = unsafeCast<E>(loadReference(data, _offset));
      return true;
    }
    _current = null;
    return false;
  }
}

@patch
mixin _OperatorEqualsAndHashCode {
  /// Integers, the most common keys, compare without a dynamic call.
  @patch
  bool _equals(Object? e1, Object? e2) =>
      e1 is int && e2 is int ? e1 == e2 : e1 == e2;
}

@patch
@pragma('dartc:role', 'constantSet')
class _ConstSet {}
