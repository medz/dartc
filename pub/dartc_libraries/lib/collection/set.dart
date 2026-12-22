part of 'collection.dart';

abstract mixin class const SetBase<E>() implements Set<E> {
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
  external bool get isEmpty;
  @override
  external bool get isNotEmpty;
  @override
  external Set<R> cast<R>();
  @override
  external Iterable<E> followedBy(Iterable<E> other);
  @override
  external Iterable<T> whereType<T>();
  @override
  external void clear();
  @override
  external void addAll(Iterable<E> elements);
  @override
  external void removeAll(Iterable<Object?> elements);
  @override
  external void retainAll(Iterable<Object?> elements);
  @override
  external void removeWhere(bool Function(E element) test);
  @override
  external void retainWhere(bool Function(E element) test);
  @override
  external bool containsAll(Iterable<Object?> other);
  @override
  external Set<E> union(Set<E> other);
  @override
  external Set<E> intersection(Set<Object?> other);
  @override
  external Set<E> difference(Set<Object?> other);
  @override
  external List<E> toList({bool growable = true});
  @override
  external Iterable<T> map<T>(T Function(E element) f);
  @override
  external E get single;
  @override
  external String toString();
  @override
  external Iterable<E> where(bool Function(E element) f);
  @override
  external Iterable<T> expand<T>(Iterable<T> Function(E element) f);
  @override
  external void forEach(void Function(E element) f);
  @override
  external E reduce(E Function(E value, E element) combine);
  @override
  external T fold<T>(
    T initialValue,
    T Function(T previousValue, E element) combine,
  );
  @override
  external bool every(bool Function(E element) f);
  @override
  external String join([String separator = ""]);
  @override
  external bool any(bool Function(E element) test);
  @override
  external Iterable<E> take(int n);
  @override
  external Iterable<E> takeWhile(bool Function(E value) test);
  @override
  external Iterable<E> skip(int n);
  @override
  external Iterable<E> skipWhile(bool Function(E value) test);
  @override
  external E get first;
  @override
  external E get last;
  @override
  external E firstWhere(bool Function(E value) test, {E Function()? orElse});
  @override
  external E lastWhere(bool Function(E value) test, {E Function()? orElse});
  @override
  external E singleWhere(bool Function(E value) test, {E Function()? orElse});
  @override
  external E elementAt(int index);
  external static String setToString(Set set);
}

typedef SetMixin<E> = SetBase<E>;

mixin _UnmodifiableSetMixin<E> implements Set<E> {
  @override
  external bool add(E value);
  @override
  external void clear();
  @override
  external void addAll(Iterable<E> elements);
  @override
  external void removeAll(Iterable<Object?> elements);
  @override
  external void retainAll(Iterable<Object?> elements);
  @override
  external void removeWhere(bool Function(E element) test);
  @override
  external void retainWhere(bool Function(E element) test);
  @override
  external bool remove(Object? value);
}

class UnmodifiableSetView<E> extends SetBase<E> with _UnmodifiableSetMixin<E> {
  external new(Set<E> source);
  @override
  external bool contains(Object? element);
  @override
  external E? lookup(Object? element);
  @override
  external int get length;
  @override
  external Iterator<E> get iterator;
  @override
  external Set<E> toSet();
}
