part of 'collection.dart';

/// A [Set] over `add`, `contains`, `lookup`, `remove`, `iterator`, `length` and
/// `toSet`.
abstract mixin class const SetBase<E>() implements Set<E> {
  /// Handles a set that holds itself.
  static String setToString(Set set) => setText(set);

  @override
  bool add(E value);
  @override
  bool contains(Object? element);
  @override
  E? lookup(Object? element);
  @override
  bool remove(Object? value);
  @override
  Iterator<E> get iterator;
  @override
  Set<E> toSet();
  @override
  int get length;

  @override
  bool get isEmpty => length == 0;
  @override
  bool get isNotEmpty => length != 0;

  @override
  void clear() => removeAll(toList(growable: false));

  @override
  void addAll(Iterable<E> elements) {
    for (final element in elements) {
      add(element);
    }
  }

  @override
  void removeAll(Iterable<Object?> elements) {
    for (final element in elements) {
      remove(element);
    }
  }

  @override
  void retainAll(Iterable<Object?> elements) =>
      removeAll(toSet()..removeAll(elements));

  @override
  void removeWhere(bool Function(E element) test) =>
      removeAll(where(test).toList(growable: false));
  @override
  void retainWhere(bool Function(E element) test) =>
      removeWhere((element) => !test(element));

  @override
  bool containsAll(Iterable<Object?> other) => other.every(contains);
  @override
  Set<E> union(Set<E> other) => toSet()..addAll(other);
  @override
  Set<E> intersection(Set<Object?> other) =>
      toSet()..retainWhere(other.contains);
  @override
  Set<E> difference(Set<Object?> other) => toSet()..removeWhere(other.contains);

  @override
  Set<R> cast<R>() => Set.castFrom<E, R>(this);
  @override
  List<E> toList({bool growable = true}) =>
      List<E>.of(this, growable: growable);
  @override
  String toString() => setToString(this);

  /// Gives what an iterable makes of its iterator alone.
  Iterable<E> get _elements => _Elements<E>(this);

  @override
  Iterable<E> followedBy(Iterable<E> other) =>
      FollowedByIterable<E>(this, other);
  @override
  Iterable<T> whereType<T>() => WhereTypeIterable<T>(this);
  @override
  Iterable<T> map<T>(T Function(E element) f) => MappedIterable<E, T>(this, f);
  @override
  Iterable<E> where(bool Function(E element) f) => WhereIterable<E>(this, f);
  @override
  Iterable<T> expand<T>(Iterable<T> Function(E element) f) =>
      ExpandIterable<E, T>(this, f);
  @override
  Iterable<E> take(int n) => _elements.take(n);
  @override
  Iterable<E> takeWhile(bool Function(E value) test) =>
      TakeWhileIterable<E>(this, test);
  @override
  Iterable<E> skip(int n) => _elements.skip(n);
  @override
  Iterable<E> skipWhile(bool Function(E value) test) =>
      SkipWhileIterable<E>(this, test);
  @override
  void forEach(void Function(E element) f) {
    any((element) {
      f(element);
      return false;
    });
  }

  @override
  E reduce(E Function(E value, E element) combine) => _elements.reduce(combine);
  @override
  T fold<T>(T initialValue, T Function(T previousValue, E element) combine) =>
      _elements.fold<T>(initialValue, combine);
  @override
  bool every(bool Function(E element) f) => !any((element) => !f(element));
  @override
  bool any(bool Function(E element) test) => _elements.any(test);
  @override
  String join([String separator = '']) => _elements.join(separator);
  @override
  E get single => _elements.single;
  @override
  E get first => _elements.first;
  @override
  E get last => _elements.last;
  @override
  E firstWhere(bool Function(E value) test, {E Function()? orElse}) =>
      _elements.firstWhere(test, orElse: orElse);
  @override
  E lastWhere(bool Function(E value) test, {E Function()? orElse}) =>
      _elements.lastWhere(test, orElse: orElse);
  @override
  E singleWhere(bool Function(E value) test, {E Function()? orElse}) =>
      _elements.singleWhere(test, orElse: orElse);
  @override
  E elementAt(int index) => _elements.elementAt(index);
}

final class _Elements<E>(final Set<E> _source) extends Iterable<E> {
  @override
  Iterator<E> get iterator => _source.iterator;
}

typedef SetMixin<E> = SetBase<E>;

/// A view of a set that cannot be changed through it.
class UnmodifiableSetView<E>(Set<E> source)
    extends SetBase<E>
    with UnmodifiableElementsOfSet<E> {
  final Set<E> _source = source;

  @override
  bool contains(Object? element) => _source.contains(element);
  @override
  E? lookup(Object? element) => _source.lookup(element);
  @override
  int get length => _source.length;
  @override
  Iterator<E> get iterator => _source.iterator;
  @override
  Set<E> toSet() => _source.toSet();
}
