part of 'collection.dart';

abstract mixin class const ListBase<E>() implements List<E> {
  @override
  external Iterator<E> get iterator;
  @override
  external E elementAt(int index);
  @override
  external Iterable<E> followedBy(Iterable<E> other);
  @override
  external void forEach(void Function(E element) action);
  @override
  external bool get isEmpty;
  @override
  external bool get isNotEmpty;
  @override
  external E get first;
  @override
  external set first(E value);
  @override
  external E get last;
  @override
  external set last(E value);
  @override
  external E get single;
  @override
  external bool contains(Object? element);
  @override
  external bool every(bool Function(E element) test);
  @override
  external bool any(bool Function(E element) test);
  @override
  external E firstWhere(bool Function(E element) test, {E Function()? orElse});
  @override
  external E lastWhere(bool Function(E element) test, {E Function()? orElse});
  @override
  external E singleWhere(bool Function(E element) test, {E Function()? orElse});
  @override
  external String join([String separator = ""]);
  @override
  external Iterable<E> where(bool Function(E element) test);
  @override
  external Iterable<T> whereType<T>();
  @override
  external Iterable<T> map<T>(T Function(E element) f);
  @override
  external Iterable<T> expand<T>(Iterable<T> Function(E element) f);
  @override
  external E reduce(E Function(E previousValue, E element) combine);
  @override
  external T fold<T>(
    T initialValue,
    T Function(T previousValue, E element) combine,
  );
  @override
  external Iterable<E> skip(int count);
  @override
  external Iterable<E> skipWhile(bool Function(E element) test);
  @override
  external Iterable<E> take(int count);
  @override
  external Iterable<E> takeWhile(bool Function(E element) test);
  @override
  external List<E> toList({bool growable = true});
  @override
  external Set<E> toSet();
  @override
  external void add(E element);
  @override
  external void addAll(Iterable<E> iterable);
  @override
  external bool remove(Object? element);
  @override
  external void removeWhere(bool Function(E element) test);
  @override
  external void retainWhere(bool Function(E element) test);
  @override
  external void clear();
  @override
  external List<R> cast<R>();
  @override
  external E removeLast();
  @override
  external void sort([int Function(E a, E b)? compare]);
  @override
  external void shuffle([Random? random]);
  @override
  external Map<int, E> asMap();
  @override
  external List<E> operator +(List<E> other);
  @override
  external List<E> sublist(int start, [int? end]);
  @override
  external Iterable<E> getRange(int start, int end);
  @override
  external void removeRange(int start, int end);
  @override
  external void fillRange(int start, int end, [E? fill]);
  @override
  external void setRange(
    int start,
    int end,
    Iterable<E> iterable, [
    int skipCount = 0,
  ]);
  @override
  external void replaceRange(int start, int end, Iterable<E> newContents);
  @override
  external int indexOf(Object? element, [int start = 0]);
  @override
  external int indexWhere(bool Function(E element) test, [int start = 0]);
  @override
  external int lastIndexOf(Object? element, [int? start]);
  @override
  external int lastIndexWhere(bool Function(E element) test, [int? start]);
  @override
  external void insert(int index, E element);
  @override
  external E removeAt(int index);
  @override
  external void insertAll(int index, Iterable<E> iterable);
  @override
  external void setAll(int index, Iterable<E> iterable);
  @override
  external Iterable<E> get reversed;
  @override
  external String toString();
  external static String listToString(List<Object?> list);
}

typedef ListMixin<E> = ListBase<E>;
