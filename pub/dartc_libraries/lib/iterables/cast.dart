part of 'iterables.dart';

/// The elements of [_source] as instances of [T], checked when they are read.
final class CastIterable<S, T>(final Iterable<S> _source) extends Iterable<T> {
  @override
  Iterator<T> get iterator => CastIterator(_source.iterator);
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
  Iterable<T> skip(int count) => CastIterable(_source.skip(count));
  @override
  Iterable<T> take(int count) => CastIterable(_source.take(count));
  @override
  Iterable<R> cast<R>() => CastIterable(_source);
}

final class CastIterator<S, T>(final Iterator<S> _source)
    implements Iterator<T> {
  @override
  bool moveNext() => _source.moveNext();
  @override
  T get current => _source.current as T;
}

/// As [CastIterable] for a list. A value that is stored must also be an [S].
final class CastList<S, T>(final List<S> _source)
    extends ListBase<T>
    implements List<T> {
  @override
  int get length => _source.length;
  @override
  set length(int newLength) => _source.length = newLength;
  @override
  T operator [](int index) => _source[index] as T;
  @override
  void operator []=(int index, T value) => _source[index] = value as S;
  @override
  void add(T element) => _source.add(element as S);
  @override
  void addAll(Iterable<T> iterable) => _source.addAll(CastIterable(iterable));
  @override
  void insert(int index, T element) => _source.insert(index, element as S);
  @override
  void insertAll(int index, Iterable<T> iterable) =>
      _source.insertAll(index, CastIterable(iterable));
  @override
  void setAll(int index, Iterable<T> iterable) =>
      _source.setAll(index, CastIterable(iterable));
  @override
  void setRange(
    int start,
    int end,
    Iterable<T> iterable, [
    int skipCount = 0,
  ]) => _source.setRange(start, end, CastIterable(iterable), skipCount);
  @override
  void replaceRange(int start, int end, Iterable<T> newContents) =>
      _source.replaceRange(start, end, CastIterable(newContents));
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
  List<R> cast<R>() => CastList(_source);
}

final class CastSet<S, T>(
  final Set<S> _source,
  final Set<R> Function<R>()? _create,
) extends SetBase<T> implements Set<T> {
  @override
  Iterator<T> get iterator => CastIterator(_source.iterator);
  @override
  int get length => _source.length;
  @override
  bool contains(Object? element) => _source.contains(element);
  @override
  T? lookup(Object? element) => _source.lookup(element) as T?;
  @override
  bool add(T value) => _source.add(value as S);
  @override
  bool remove(Object? value) => _source.remove(value);
  @override
  void clear() => _source.clear();
  @override
  Set<T> toSet() => (_create?.call<T>() ?? <T>{})..addAll(this);
  @override
  Set<T> union(Set<T> other) => toSet()..addAll(other);
  @override
  Set<R> cast<R>() => CastSet(_source, _create);
}

final class CastMap<K, V, K2, V2>(final Map<K, V> _source)
    extends MapBase<K2, V2>
    implements Map<K2, V2> {
  @override
  int get length => _source.length;
  @override
  Iterable<K2> get keys => CastIterable(_source.keys);
  @override
  Iterable<V2> get values => CastIterable(_source.values);
  @override
  bool containsKey(Object? key) => _source.containsKey(key);
  @override
  bool containsValue(Object? value) => _source.containsValue(value);
  @override
  V2? operator [](Object? key) => _source[key] as V2?;
  @override
  void operator []=(K2 key, V2 value) => _source[key as K] = value as V;
  @override
  V2 putIfAbsent(K2 key, V2 Function() ifAbsent) =>
      _source.putIfAbsent(key as K, () => ifAbsent() as V) as V2;
  @override
  V2 update(K2 key, V2 Function(V2 value) update, {V2 Function()? ifAbsent}) =>
      _source.update(
        key as K,
        (value) => update(value as V2) as V,
        ifAbsent: ifAbsent == null ? null : () => ifAbsent() as V,
      ) as V2;
  @override
  void updateAll(V2 Function(K2 key, V2 value) update) =>
      _source.updateAll((key, value) => update(key as K2, value as V2) as V);
  @override
  void forEach(void Function(K2 key, V2 value) action) =>
      _source.forEach((key, value) => action(key as K2, value as V2));
  @override
  void removeWhere(bool Function(K2 key, V2 value) test) =>
      _source.removeWhere((key, value) => test(key as K2, value as V2));
  @override
  V2? remove(Object? key) => _source.remove(key) as V2?;
  @override
  void clear() => _source.clear();
  @override
  Map<RK, RV> cast<RK, RV>() => CastMap<K, V, RK, RV>(_source);
}
