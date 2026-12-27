part of 'iterables.dart';

/// The one hash map, which keeps the order in which its keys were added.
base class HashedMap<K, V>(super.keying)
    extends HashTable<K>
    with MapBase<K, V>
    implements Map<K, V> {
  Storage<V> _values = Storage<V>.empty();

  @override
  void packEntries(int capacity) =>
      _values = capacity == 0 ? Storage<V>.empty() : pack(_values, capacity);

  /// Fills the empty [map] with the keys and values that take turns in [parts]
  /// from [start] on, if the keys are the very objects that [other] has and has
  /// no room beside. Then they are known to differ, and both maps have one table
  /// of them.
  static bool fillLike<K, V>(
    HashedMap<K, V> map,
    HashedMap<K, V> other,
    List<V> parts,
    int start,
  ) {
    final count = parts.length - start >> 1;
    if (count != other.used || !other.lendsKeys) return false;
    final keys = other.keySlots, values = Storage<V>(count);
    for (var i = 0; i < count; i++) {
      if (!identical(keys[i], parts[start + 2 * i])) return false;
      values[i] = parts[start + 2 * i + 1];
    }
    map.shareKeys(other);
    map._values = values;
    return true;
  }

  @override
  int get length => count;
  @override
  bool get isEmpty => count == 0;
  @override
  void clear() => removeAllKeys();
  @override
  bool containsKey(Object? key) => _find(key).index >= 0;

  @override
  V? operator [](Object? key) {
    final index = _find(key).index;
    return index < 0 ? null : _values[index];
  }

  @override
  void operator []=(K key, V value) {
    final place = _find(key, adds: true);
    // Adding a key may replace the storage of the values.
    final at = place.index < 0 ? _addNew(key, place) : place.index;
    _values[at] = value;
  }

  @override
  V putIfAbsent(K key, V Function() ifAbsent) {
    final place = _find(key, adds: true), changes = this.changes;
    if (place.index >= 0) return _values[place.index];
    final value = ifAbsent();
    if (changes != this.changes) return this[key] = value;
    final at = _addNew(key, place);
    return _values[at] = value;
  }

  @override
  V update(K key, V Function(V value) update, {V Function()? ifAbsent}) {
    final index = _find(key, adds: true).index;
    if (index < 0) {
      if (ifAbsent == null) throw absentKey(key);
      return this[key] = ifAbsent();
    }
    final changes = this.changes;
    final value = update(_values[index]);
    checkChanges(changes);
    return _values[index] = value;
  }

  @override
  void updateAll(V Function(K key, V value) update) {
    final changes = this.changes, removed = _removed;
    for (var i = 0; i < used; i++) {
      if (removed != null && _isRemoved(removed, i)) continue;
      final value = update(keySlots[i], _values[i]);
      checkChanges(changes);
      _values[i] = value;
    }
  }

  @override
  void forEach(void Function(K key, V value) action) {
    final changes = this.changes, removed = _removed;
    for (var i = 0; i < used; i++) {
      if (removed != null && _isRemoved(removed, i)) continue;
      action(keySlots[i], _values[i]);
      checkChanges(changes);
    }
  }

  @override
  void addAll(Map<K, V> other) {
    if (other is HashedMap<K, V> && copyKeys(other)) {
      _values = other.pack(other._values, other.capacity);
      return;
    }
    if (isEmpty) reserve(other.length);
    other.forEach((key, value) => this[key] = value);
  }

  @override
  V? remove(Object? key) {
    final index = removeKey(key);
    if (index < 0) return null;
    final value = _values[index];
    _values.clear(index, index + 1);
    if (count == 0) removeAllKeys();
    return value;
  }

  @override
  void removeWhere(bool Function(K key, V value) test) =>
      removeIndices((index) => test(keySlots[index], _values[index]));

  @override
  Iterable<K> get keys => _HashKeys<K>(this);
  @override
  Iterable<V> get values => _HashValues<V>(this);
  @override
  Iterable<MapEntry<K, V>> get entries => _HashEntries<K, V>(this);
}

/// A constant map, or one that `Map.unmodifiable` creates.
final class ConstantMap<K, V>._(Storage<K> keys, int length)
    extends HashedMap<K, V>
    with LazyTable<K>, UnmodifiableEntries<K, V> {
  factory of(Map<K, V> other) {
    final source = HashedMap<K, V>(const EqualKeys())..addAll(other);
    return ConstantMap._(source.keySlots, source.length)
      .._values = source._values;
  }

  /// [keys] are all different.
  this : super(const EqualKeys()) {
    adopt(keys, length);
  }
}

final class _HashKeys<K>(final HashTable<K> _table)
    extends Iterable<K>
    implements Sized<K> {
  @override
  Iterator<K> get iterator => HashIterator<K>(_table, _table.keySlots);
  @override
  int get length => _table.count;
  @override
  bool get isEmpty => length == 0;
  @override
  bool contains(Object? element) => _table._find(element).index >= 0;
}

final class _HashValues<V>(final HashedMap<Object?, V> _map)
    extends Iterable<V>
    implements Sized<V> {
  @override
  Iterator<V> get iterator => HashIterator<V>(_map, _map._values);
  @override
  int get length => _map.count;
  @override
  bool get isEmpty => length == 0;
}

final class _HashEntries<K, V>(final HashedMap<K, V> _map)
    extends Iterable<MapEntry<K, V>>
    implements Sized<MapEntry<K, V>> {
  @override
  Iterator<MapEntry<K, V>> get iterator => _HashEntryIterator<K, V>(
    HashIterator<K>(_map, _map.keySlots),
    _map._values,
  );
  @override
  int get length => _map.count;
  @override
  bool get isEmpty => length == 0;
}

final class _HashEntryIterator<K, V>(
  final HashIterator<K> _keys,
  final Storage<V> _values,
) implements Iterator<MapEntry<K, V>> {
  V? _value;

  @override
  bool moveNext() {
    final isFound = _keys.moveNext();
    _value = isFound ? _values[_keys.index] : null;
    return isFound;
  }

  @override
  MapEntry<K, V> get current => MapEntry<K, V>(_keys.current, _value as V);
}

/// The one hash set, which keeps the order in which its elements were added.
base class HashedSet<E>(super.keying)
    extends HashTable<E>
    with SetBase<E>
    implements Set<E> {
  @override
  void packEntries(int capacity) {}

  @override
  int get length => count;
  @override
  Iterator<E> get iterator => HashIterator<E>(this, keySlots);
  @override
  void clear() => removeAllKeys();

  @override
  bool contains(Object? element) => _find(element).index >= 0;

  @override
  E? lookup(Object? element) {
    final index = _find(element).index;
    return index < 0 ? null : keySlots[index];
  }

  @override
  bool add(E value) {
    final place = _find(value, adds: true);
    if (place.index >= 0) return false;
    _addNew(value, place);
    return true;
  }

  @override
  void addAll(Iterable<E> elements) {
    if (elements is HashedSet<E> && copyKeys(elements)) return;
    if (length == 0 && isSized(elements)) reserve(elements.length);
    for (final element in elements) {
      add(element);
    }
  }

  @override
  bool remove(Object? value) => removeKey(value) >= 0;

  @override
  void removeWhere(bool Function(E element) test) =>
      removeIndices((index) => test(keySlots[index]));
  @override
  void retainWhere(bool Function(E element) test) =>
      removeIndices((index) => !test(keySlots[index]));

  @override
  bool any(bool Function(E element) test) {
    final changes = this.changes, removed = _removed;
    for (var i = 0; i < used; i++) {
      if (removed != null && _isRemoved(removed, i)) continue;
      if (test(keySlots[i])) return true;
      checkChanges(changes);
    }
    return false;
  }

  /// A set that compares its elements in the same way.
  @override
  Set<E> toSet() => HashedSet<E>(keying)..addAll(this);
}

/// A constant set, or one that `Set.unmodifiable` creates.
final class ConstantSet<E>._(Storage<E> elements, int length)
    extends HashedSet<E>
    with LazyTable<E>, UnmodifiableElementsOfSet<E> {
  factory of(Iterable<E> elements) {
    final source = HashedSet<E>(const EqualKeys())..addAll(elements);
    return ConstantSet._(source.keySlots, source.length);
  }

  /// [elements] are all different.
  this : super(const EqualKeys()) {
    adopt(elements, length);
  }

  @override
  Set<E> toSet() => HashedSet<E>(keying)..addAll(this);
}
