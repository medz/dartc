part of 'iterables.dart';

/// The elements of [_source] as instances of [T], checked when they are read.
/// No view here has the type of what it reads as an argument, so that one code
/// serves all sources.
final class CastIterable<T>(final Iterable<Object?> _source)
    extends Iterable<T> {
  @override
  Iterator<T> get iterator => CastIterator<T>(_source);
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

final class CastIterator<T>(super.source)
    extends Walker<Object?>
    implements Iterator<T> {
  @override
  bool moveNext() => advance();
  @override
  T get current => _value as T;
}

/// As [CastIterable] for a list. A value that is stored must also have the type
/// that the source has for its elements, which [_checked] tests.
abstract final class _CastList<T>(final List<Object?> _source)
    extends ListBase<T>
    implements List<T> {
  Object? _checked(Object? value);

  @override
  Iterator<T> get iterator => CastIterator<T>(_source);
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
  void addAll(Iterable<T> iterable) {
    // A source of fixed length refuses this.
    _source.addAll(const <Never>[]);
    iterable.forEach(add);
  }

  @override
  void insert(int index, T element) => _source.insert(index, _checked(element));
  @override
  void insertAll(int index, Iterable<T> iterable) =>
      _source.insertAll(index, _ofSource(iterable));
  @override
  void setAll(int index, Iterable<T> iterable) =>
      _source.setAll(index, _ofSource(iterable));
  @override
  void setRange(
    int start,
    int end,
    Iterable<T> iterable, [
    int skipCount = 0,
  ]) => _source.setRange(
    start,
    end,
    _ofSource(iterable.skip(skipCount).take(end - start)),
  );
  @override
  void replaceRange(int start, int end, Iterable<T> newContents) =>
      _source.replaceRange(start, end, _ofSource(newContents));

  /// A list with [elements] that has the type of the source, which takes no
  /// other. Each element is checked when it is added.
  List<Object?> _ofSource(Iterable<T> elements) {
    final result = _source.take(0).toList();
    for (final element in elements) {
      result.add(element);
    }
    return result;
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
}

final class CastList<S, T>(super._source) extends _CastList<T> {
  @override
  Object? _checked(Object? value) => value as S;
  @override
  List<R> cast<R>() => CastList<S, R>(_source);
}

/// As [_CastList] for a set.
abstract final class _CastSet<T>(
  final Set<Object?> _source,
  final Set<R> Function<R>()? _create,
) extends SetBase<T> implements Set<T> {
  Object? _checked(Object? value);

  @override
  Iterator<T> get iterator => CastIterator<T>(_source);
  @override
  int get length => _source.length;
  @override
  T get last => _source.last as T;
  @override
  T elementAt(int index) => _source.elementAt(index) as T;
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
}

final class CastSet<S, T>(super._source, super._create) extends _CastSet<T> {
  @override
  Object? _checked(Object? value) => value as S;
  @override
  Set<R> cast<R>() => CastSet<S, R>(_source, _create);
}

/// As [_CastList] for a map.
abstract final class _CastMap<K, V>(final Map<Object?, Object?> _source)
    extends MapBase<K, V>
    implements Map<K, V> {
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
  void forEach(void Function(K key, V value) action) =>
      _source.forEach((key, value) => action(key as K, value as V));
  @override
  void removeWhere(bool Function(K key, V value) test) =>
      _source.removeWhere((key, value) => test(key as K, value as V));
  @override
  V? remove(Object? key) => _source.remove(key) as V?;
  @override
  void clear() => _source.clear();
}

final class CastMap<K, V, K2, V2>(super._source) extends _CastMap<K2, V2> {
  @override
  void operator []=(K2 key, V2 value) => _source[key as K] = value as V;
  @override
  V2 putIfAbsent(K2 key, V2 Function() ifAbsent) =>
      _own.putIfAbsent(key as K, () => ifAbsent() as V) as V2;
  @override
  V2 update(K2 key, V2 Function(V2 value) update, {V2 Function()? ifAbsent}) =>
      _own.update(
        key as K,
        (value) => update(value as V2) as V,
        ifAbsent: ifAbsent == null ? null : () => ifAbsent() as V,
      ) as V2;
  @override
  void updateAll(V2 Function(K2 key, V2 value) update) =>
      _own.updateAll((key, value) => update(key as K2, value as V2) as V);

  /// The source as what takes functions that return a [V].
  Map<K, V> get _own => known<Map<K, V>>(_source);

  @override
  Map<RK, RV> cast<RK, RV>() => CastMap<K, V, RK, RV>(_source);
}
