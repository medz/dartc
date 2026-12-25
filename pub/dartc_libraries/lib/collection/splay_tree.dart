part of 'collection.dart';

/// A map in the order of its keys.
final class SplayTreeMap<K, V>([super.compare, super.isValidKey])
    extends _SortedTree<K, _MapNode<K, V>>
    with MapBase<K, V> {
  factory from(
    Map<Object?, Object?> other, [
    int Function(K key1, K key2)? compare,
    bool Function(dynamic potentialKey)? isValidKey,
  ]) => SplayTreeMap<K, V>(compare, isValidKey)..fillFrom(other);
  factory of(
    Map<K, V> other, [
    int Function(K key1, K key2)? compare,
    bool Function(dynamic potentialKey)? isValidKey,
  ]) => SplayTreeMap<K, V>(compare, isValidKey)..addAll(other);
  factory fromIterable(
    Iterable iterable, {
    K Function(dynamic element)? key,
    V Function(dynamic element)? value,
    int Function(K key1, K key2)? compare,
    bool Function(dynamic potentialKey)? isValidKey,
  }) =>
      SplayTreeMap<K, V>(compare, isValidKey)
        ..fillFromEach(iterable, key, value);
  factory fromIterables(
    Iterable<K> keys,
    Iterable<V> values, [
    int Function(K key1, K key2)? compare,
    bool Function(dynamic potentialKey)? isValidKey,
  ]) => SplayTreeMap<K, V>(compare, isValidKey)..fillFromPairs(keys, values);

  @override
  int get length => _length;
  @override
  bool get isEmpty => _length == 0;
  @override
  bool containsKey(Object? key) => _findAny(key) != null;
  @override
  V? operator [](Object? key) => _findAny(key)?.value;

  @override
  void operator []=(K key, V value) {
    final node = _seek(key);
    if (node == null) {
      _insert(_MapNode<K, V>(key, value));
    } else {
      node.value = value;
    }
  }

  @override
  V putIfAbsent(K key, V Function() ifAbsent) {
    final node = _find(key);
    if (node != null) return node.value;
    final value = ifAbsent();
    this[key] = value;
    return value;
  }

  @override
  V update(K key, V Function(V value) update, {V Function()? ifAbsent}) {
    final node = _find(key);
    if (node == null) {
      if (ifAbsent == null) throw absentKey(key);
      return this[key] = ifAbsent();
    }
    final changes = _changes;
    final value = update(node.value);
    if (changes != _changes) throw ConcurrentModificationError(this);
    return node.value = value;
  }

  @override
  void updateAll(V Function(K key, V value) update) =>
      _forEachNode((node) => node.value = update(node.key, node.value));
  @override
  void forEach(void Function(K key, V value) action) =>
      _forEachNode((node) => action(node.key, node.value));

  @override
  V? remove(Object? key) => _remove(key)?.value;
  @override
  void clear() => _clear();

  @override
  Iterable<K> get keys => _TreeKeys<K, V>(this);
  @override
  Iterable<V> get values => _TreeValues<K, V>(this);
  @override
  Iterable<MapEntry<K, V>> get entries => _TreeEntries<K, V>(this);

  K? firstKey() => _firstNode()?.key;
  K? lastKey() => _lastNode()?.key;

  K? lastKeyBefore(K key) {
    K? best;
    for (var node = _root; node != null;) {
      final isBefore = _compare(node.key, key) < 0;
      if (isBefore) best = node.key;
      node = isBefore ? node.right : node.left;
    }
    return best;
  }

  K? firstKeyAfter(K key) {
    K? best;
    for (var node = _root; node != null;) {
      final isAfter = _compare(node.key, key) > 0;
      if (isAfter) best = node.key;
      node = isAfter ? node.left : node.right;
    }
    return best;
  }
}

final class _MapNode<K, V>(super.key, var V value)
    extends _Node<K, _MapNode<K, V>>;

final class _TreeKeys<K, V>(final SplayTreeMap<K, V> _map)
    extends Iterable<K>
    implements Sized<K> {
  @override
  Iterator<K> get iterator => _KeyWalk<K, _MapNode<K, V>>(_map);
  @override
  int get length => _map.length;
  @override
  bool get isEmpty => _map.isEmpty;
  @override
  bool contains(Object? element) => _map.containsKey(element);
}

final class _TreeValues<K, V>(final SplayTreeMap<K, V> _map)
    extends Iterable<V>
    implements Sized<V> {
  @override
  Iterator<V> get iterator => _ValueWalk<K, V>(_map);
  @override
  int get length => _map.length;
  @override
  bool get isEmpty => _map.isEmpty;
}

final class _TreeEntries<K, V>(final SplayTreeMap<K, V> _map)
    extends Iterable<MapEntry<K, V>>
    implements Sized<MapEntry<K, V>> {
  @override
  Iterator<MapEntry<K, V>> get iterator => _EntryWalk<K, V>(_map);
  @override
  int get length => _map.length;
  @override
  bool get isEmpty => _map.isEmpty;
}

base class _MapWalk<K, V>(super._tree) extends _NodeWalk<K, _MapNode<K, V>> {
  /// The value that the node had when it was reached.
  V? _value;

  @override
  bool moveNext() {
    final hasNode = super.moveNext();
    _value = _node?.value;
    return hasNode;
  }
}

final class _ValueWalk<K, V>(super._tree)
    extends _MapWalk<K, V>
    implements Iterator<V> {
  @override
  V get current => _value as V;
}

final class _EntryWalk<K, V>(super._tree)
    extends _MapWalk<K, V>
    implements Iterator<MapEntry<K, V>> {
  @override
  MapEntry<K, V> get current => MapEntry<K, V>(_node!.key, _value as V);
}

/// A set in the order of its elements.
final class SplayTreeSet<E>([super.compare, super.isValidKey])
    extends _SortedTree<E, _SetNode<E>>
    with SetBase<E> {
  factory from(
    Iterable elements, [
    int Function(E key1, E key2)? compare,
    bool Function(dynamic potentialKey)? isValidKey,
  ]) => SplayTreeSet<E>(compare, isValidKey)..addEach(elements);
  factory of(
    Iterable<E> elements, [
    int Function(E key1, E key2)? compare,
    bool Function(dynamic potentialKey)? isValidKey,
  ]) => SplayTreeSet<E>(compare, isValidKey)..addAll(elements);

  @override
  Iterator<E> get iterator => _KeyWalk<E, _SetNode<E>>(this);
  @override
  int get length => _length;

  @override
  E get first => (_firstNode() ?? (throw noElement())).key;
  @override
  E get last => (_lastNode() ?? (throw noElement())).key;

  @override
  bool contains(Object? element) => _findAny(element) != null;
  @override
  E? lookup(Object? object) => _findAny(object)?.key;

  @override
  bool add(E element) {
    if (_seek(element) != null) return false;
    _insert(_SetNode<E>(element));
    return true;
  }

  @override
  bool remove(Object? object) => _remove(object) != null;

  /// What [elements] do not find goes even if this set could not find it.
  @override
  void retainAll(Iterable<Object?> elements) {
    final kept = SplayTreeSet<E>(_compare, _isValidKey);
    for (final element in elements) {
      if (_findAny(element) case final own?) kept.add(own.key);
    }
    _root = kept._root;
    _length = kept._length;
    _changes++;
  }

  @override
  void clear() => _clear();
  @override
  Set<E> toSet() => SplayTreeSet<E>(_compare, _isValidKey)..addAll(this);
}

final class _SetNode<E>(super.key) extends _Node<E, _SetNode<E>>;
