part of 'collection.dart';

final class SplayTreeMap<K, V> extends MapBase<K, V> {
  external new([
    int Function(K key1, K key2)? compare,
    bool Function(dynamic potentialKey)? isValidKey,
  ]);
  external factory from(
    Map<Object?, Object?> other, [
    int Function(K key1, K key2)? compare,
    bool Function(dynamic potentialKey)? isValidKey,
  ]);
  external factory of(
    Map<K, V> other, [
    int Function(K key1, K key2)? compare,
    bool Function(dynamic potentialKey)? isValidKey,
  ]);
  external factory fromIterable(
    Iterable iterable, {
    K Function(dynamic element)? key,
    V Function(dynamic element)? value,
    int Function(K key1, K key2)? compare,
    bool Function(dynamic potentialKey)? isValidKey,
  });
  external factory fromIterables(
    Iterable<K> keys,
    Iterable<V> values, [
    int Function(K key1, K key2)? compare,
    bool Function(dynamic potentialKey)? isValidKey,
  ]);
  @override
  external V? operator [](Object? key);
  @override
  external V? remove(Object? key);
  @override
  external void operator []=(K key, V value);
  @override
  external V putIfAbsent(K key, V Function() ifAbsent);
  @override
  external V update(
    K key,
    V Function(V value) update, {
    V Function()? ifAbsent,
  });
  @override
  external void updateAll(V Function(K key, V value) update);
  @override
  external void addAll(Map<K, V> other);
  @override
  external bool get isEmpty;
  @override
  external bool get isNotEmpty;
  @override
  external void forEach(void Function(K key, V value) action);
  @override
  external int get length;
  @override
  external void clear();
  @override
  external bool containsKey(Object? key);
  @override
  external bool containsValue(Object? value);
  @override
  external Iterable<K> get keys;
  @override
  external Iterable<V> get values;
  @override
  external Iterable<MapEntry<K, V>> get entries;
  external K? firstKey();
  external K? lastKey();
  external K? lastKeyBefore(K key);
  external K? firstKeyAfter(K key);
}

final class SplayTreeSet<E> extends SetBase<E> {
  external new([
    int Function(E key1, E key2)? compare,
    bool Function(dynamic potentialKey)? isValidKey,
  ]);
  external factory from(
    Iterable elements, [
    int Function(E key1, E key2)? compare,
    bool Function(dynamic potentialKey)? isValidKey,
  ]);
  external factory of(
    Iterable<E> elements, [
    int Function(E key1, E key2)? compare,
    bool Function(dynamic potentialKey)? isValidKey,
  ]);
  @override
  external Set<R> cast<R>();
  @override
  external Iterator<E> get iterator;
  @override
  external int get length;
  @override
  external bool get isEmpty;
  @override
  external bool get isNotEmpty;
  @override
  external E get first;
  @override
  external E get last;
  @override
  external E get single;
  @override
  external bool contains(Object? element);
  @override
  external bool add(E element);
  @override
  external bool remove(Object? object);
  @override
  external void addAll(Iterable<E> elements);
  @override
  external void removeAll(Iterable<Object?> elements);
  @override
  external void retainAll(Iterable<Object?> elements);
  @override
  external E? lookup(Object? object);
  @override
  external Set<E> intersection(Set<Object?> other);
  @override
  external Set<E> difference(Set<Object?> other);
  @override
  external Set<E> union(Set<E> other);
  @override
  external void clear();
  @override
  external Set<E> toSet();
  @override
  external String toString();
}
