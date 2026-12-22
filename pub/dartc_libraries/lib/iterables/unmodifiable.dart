part of 'iterables.dart';

UnsupportedError _fixed() => UnsupportedError('The length cannot change');
UnsupportedError _constant() => UnsupportedError('This cannot be modified');

/// Refuses each operation that needs a growable list.
mixin FixedLength<E> implements List<E> {
  @override
  set length(int newLength) => throw _fixed();
  @override
  void add(E value) => throw _fixed();
  @override
  void addAll(Iterable<E> iterable) => throw _fixed();
  @override
  void insert(int index, E element) => throw _fixed();
  @override
  void insertAll(int index, Iterable<E> iterable) => throw _fixed();
  @override
  bool remove(Object? value) => throw _fixed();
  @override
  E removeAt(int index) => throw _fixed();
  @override
  E removeLast() => throw _fixed();
  @override
  void removeWhere(bool Function(E element) test) => throw _fixed();
  @override
  void retainWhere(bool Function(E element) test) => throw _fixed();
  @override
  void removeRange(int start, int end) => throw _fixed();
  @override
  void replaceRange(int start, int end, Iterable<E> replacements) =>
      throw _fixed();
  @override
  void clear() => throw _fixed();
}

/// Refuses each operation that changes an element.
mixin UnmodifiableElements<E> implements List<E> {
  @override
  void operator []=(int index, E value) => throw _constant();
  @override
  set first(E value) => throw _constant();
  @override
  set last(E value) => throw _constant();
  @override
  void setAll(int index, Iterable<E> iterable) => throw _constant();
  @override
  void setRange(
    int start,
    int end,
    Iterable<E> iterable, [
    int skipCount = 0,
  ]) => throw _constant();
  @override
  void fillRange(int start, int end, [E? fillValue]) => throw _constant();
  @override
  void sort([int Function(E a, E b)? compare]) => throw _constant();
  @override
  void shuffle([Random? random]) => throw _constant();
}

mixin UnmodifiableElementsOfSet<E> implements Set<E> {
  @override
  bool add(E value) => throw _constant();
  @override
  void addAll(Iterable<E> elements) => throw _constant();
  @override
  bool remove(Object? value) => throw _constant();
  @override
  void removeAll(Iterable<Object?> elements) => throw _constant();
  @override
  void retainAll(Iterable<Object?> elements) => throw _constant();
  @override
  void removeWhere(bool Function(E element) test) => throw _constant();
  @override
  void retainWhere(bool Function(E element) test) => throw _constant();
  @override
  void clear() => throw _constant();
}

mixin UnmodifiableEntries<K, V> implements Map<K, V> {
  @override
  void operator []=(K key, V value) => throw _constant();
  @override
  void addAll(Map<K, V> other) => throw _constant();
  @override
  void addEntries(Iterable<MapEntry<K, V>> newEntries) => throw _constant();
  @override
  V putIfAbsent(K key, V Function() ifAbsent) => throw _constant();
  @override
  V update(K key, V Function(V value) update, {V Function()? ifAbsent}) =>
      throw _constant();
  @override
  void updateAll(V Function(K key, V value) update) => throw _constant();
  @override
  V? remove(Object? key) => throw _constant();
  @override
  void removeWhere(bool Function(K key, V value) test) => throw _constant();
  @override
  void clear() => throw _constant();
}
