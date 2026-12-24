part of 'iterables.dart';

/// The elements of [_source] as instances of [T], checked when they are read.
/// No view here has the type of what it reads as an argument, so that one code
/// serves all sources.
final class CastIterable<T>(final Iterable<Object?> _source)
    extends Iterable<T> {
  @override
  Iterator<T> get iterator => CastIterator<T>(_source.iterator);
  @override
  int get length => _source.length;
  @override
  bool get isEmpty => _source.isEmpty;
  @override
  T get first => _source.first as T;
  @override
  T get last => _source.last as T;
  @override
  T get single => _source.single as T;
  @override
  T elementAt(int index) => _source.elementAt(index) as T;
  @override
  bool contains(Object? element) => _source.contains(element);
  @override
  Iterable<T> skip(int count) => CastIterable<T>(_source.skip(count));
  @override
  Iterable<T> take(int count) => CastIterable<T>(_source.take(count));
  @override
  Iterable<R> cast<R>() => CastIterable<R>(_source);
}

final class CastIterator<T>(final Iterator<Object?> _source)
    implements Iterator<T> {
  @override
  bool moveNext() => _source.moveNext();
  @override
  T get current => _source.current as T;
}

/// As [CastIterable] for a list. A value that is stored must also have the type
/// that the source has for its elements, which [_checked] tests.
final class CastList<T>(
  final List<Object?> _source,
  final Object? Function(Object? value) _checked,
) extends ListBase<T> implements List<T> {
  @override
  int get length => _source.length;
  @override
  set length(int newLength) => _source.length = newLength;
  @override
  T operator [](int index) => _source[index] as T;
  @override
  void operator []=(int index, T value) => _source[index] = _checked(value);
  @override
  void add(T element) => _source.add(_checked(element));
  @override
  void addAll(Iterable<T> iterable) => iterable.forEach(add);
  @override
  void insert(int index, T element) => _source.insert(index, _checked(element));
  @override
  void replaceRange(int start, int end, Iterable<T> newContents) {
    final added = List<T>.of(newContents)..forEach(_checked);
    super.replaceRange(start, end, added);
  }

  @override
  bool contains(Object? element) => _source.contains(element);
  @override
  bool remove(Object? element) => _source.remove(element);
  @override
  T removeAt(int index) => _source.removeAt(index) as T;
  @override
  T removeLast() => _source.removeLast() as T;
  @override
  void removeRange(int start, int end) => _source.removeRange(start, end);
  @override
  void removeWhere(bool Function(T element) test) =>
      _source.removeWhere((element) => test(element as T));
  @override
  void retainWhere(bool Function(T element) test) =>
      _source.retainWhere((element) => test(element as T));
  @override
  void clear() => _source.clear();
  @override
  void sort([int Function(T a, T b)? compare]) =>
      _source.sort(compare == null ? null : (a, b) => compare(a as T, b as T));
  @override
  void shuffle([Random? random]) => _source.shuffle(random);
  @override
  List<R> cast<R>() => CastList<R>(_source, _checked);
}

/// As [CastList] for a set.
final class CastSet<T>(
  final Set<Object?> _source,
  final Object? Function(Object? value) _checked,
  final Set<R> Function<R>()? _create,
) extends SetBase<T> implements Set<T> {
  @override
  Iterator<T> get iterator => CastIterator<T>(_source.iterator);
  @override
  int get length => _source.length;
  @override
  bool contains(Object? element) => _source.contains(element);
  @override
  T? lookup(Object? element) => _source.lookup(element) as T?;
  @override
  bool add(T value) => _source.add(_checked(value));
  @override
  bool remove(Object? value) => _source.remove(value);
  @override
  void clear() => _source.clear();
  @override
  Set<T> toSet() => (_create?.call<T>() ?? <T>{})..addAll(this);
  @override
  Set<T> union(Set<T> other) => toSet()..addAll(other);
  @override
  Set<R> cast<R>() => CastSet<R>(_source, _checked, _create);
}

/// As [CastIterable] for a map. [_store] sets the value of a key in the source,
/// if both have the types that it has.
final class CastMap<K, V>(
  final Map<Object?, Object?> _source,
  final void Function(Object? key, Object? value) _store,
) extends MapBase<K, V> implements Map<K, V> {
  @override
  int get length => _source.length;
  @override
  Iterable<K> get keys => CastIterable<K>(_source.keys);
  @override
  Iterable<V> get values => CastIterable<V>(_source.values);
  @override
  bool containsKey(Object? key) => _source.containsKey(key);
  @override
  bool containsValue(Object? value) => _source.containsValue(value);
  @override
  V? operator [](Object? key) => _source[key] as V?;
  @override
  void operator []=(K key, V value) => _store(key, value);
  @override
  void forEach(void Function(K key, V value) action) =>
      _source.forEach((key, value) => action(key as K, value as V));
  @override
  void removeWhere(bool Function(K key, V value) test) =>
      _source.removeWhere((key, value) => test(key as K, value as V));
  @override
  V? remove(Object? key) => _source.remove(key) as V?;
  @override
  void clear() => _source.clear();
  @override
  Map<RK, RV> cast<RK, RV>() => CastMap<RK, RV>(_source, _store);
}
