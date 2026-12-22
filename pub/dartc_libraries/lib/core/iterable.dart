part of 'core.dart';

abstract mixin class Iterable<E> {
  const Iterable();
  external factory Iterable.generate(int count, [E generator(int index)?]);
  external factory Iterable.withIterator(
    Iterator<E> Function() iteratorFactory,
  );
  external const factory Iterable.empty();
  external static Iterable<T> castFrom<S, T>(Iterable<S> source);
  Iterator<E> get iterator;
  external Iterable<R> cast<R>();
  external Iterable<E> followedBy(Iterable<E> other);
  external Iterable<T> map<T>(T toElement(E e));
  external Iterable<E> where(bool test(E element));
  external Iterable<T> whereType<T>();
  external Iterable<T> expand<T>(Iterable<T> toElements(E element));
  external bool contains(Object? element);
  external void forEach(void action(E element));
  external E reduce(E combine(E value, E element));
  external T fold<T>(T initialValue, T combine(T previousValue, E element));
  external bool every(bool test(E element));
  external String join([String separator = ""]);
  external bool any(bool test(E element));
  external List<E> toList({bool growable = true});
  external Set<E> toSet();
  external int get length;
  external bool get isEmpty;
  external bool get isNotEmpty;
  external Iterable<E> take(int count);
  external Iterable<E> takeWhile(bool test(E value));
  external Iterable<E> skip(int count);
  external Iterable<E> skipWhile(bool test(E value));
  external E get first;
  external E get last;
  external E get single;
  external E firstWhere(bool test(E element), {E orElse()?});
  external E lastWhere(bool test(E element), {E orElse()?});
  external E singleWhere(bool test(E element), {E orElse()?});
  external E elementAt(int index);
  external String toString();
  external static String iterableToShortString(
    Iterable iterable, [
    String leftDelimiter = '(',
    String rightDelimiter = ')',
  ]);
  external static String iterableToFullString(
    Iterable iterable, [
    String leftDelimiter = '(',
    String rightDelimiter = ')',
  ]);
}
