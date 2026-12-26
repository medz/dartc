part of 'core.dart';

/// Elements that an [iterator] reads one after another.
abstract mixin class Iterable<E> {
  const Iterable();

  factory Iterable.generate(int count, [E Function(int index)? generator]) =>
      count <= 0
      ? EmptyIterable<E>()
      : GeneratedView<E>(count, generator ?? (index) => index as E);
  factory Iterable.withIterator(Iterator<E> Function() iteratorFactory) =
      IteratorIterable<E>;
  const factory Iterable.empty() = EmptyIterable<E>;

  static Iterable<T> castFrom<S, T>(Iterable<S> source) =>
      CastIterable<T>(source);

  static String iterableToShortString(
    Iterable iterable, [
    String leftDelimiter = '(',
    String rightDelimiter = ')',
  ]) => shortText(iterable, leftDelimiter, rightDelimiter);

  static String iterableToFullString(
    Iterable iterable, [
    String leftDelimiter = '(',
    String rightDelimiter = ')',
  ]) => fullText(iterable, leftDelimiter, rightDelimiter);

  Iterator<E> get iterator;

  Iterable<R> cast<R>() => CastIterable<R>(this);
  Iterable<E> followedBy(Iterable<E> other) =>
      FollowedByIterable<E>(this, other);
  Iterable<T> map<T>(T Function(E e) toElement) =>
      MappedIterable<E, T>(this, toElement);
  Iterable<E> where(bool Function(E element) test) =>
      WhereIterable<E>(this, test);
  Iterable<T> whereType<T>() => WhereTypeIterable<T>(this);
  Iterable<T> expand<T>(Iterable<T> Function(E element) toElements) =>
      ExpandIterable<E, T>(this, toElements);
  Iterable<E> take(int count) =>
      TakeIterable<E>(this, RangeError.checkNotNegative(count, 'count'));
  Iterable<E> takeWhile(bool Function(E value) test) =>
      TakeWhileIterable<E>(this, test);
  Iterable<E> skip(int count) =>
      SkipIterable<E>(this, RangeError.checkNotNegative(count, 'count'));
  Iterable<E> skipWhile(bool Function(E value) test) =>
      SkipWhileIterable<E>(this, test);

  List<E> toList({bool growable = true}) =>
      List<E>.of(this, growable: growable);
  Set<E> toSet() => Set<E>.of(this);

  int get length {
    var count = 0;
    for (final rest = iterator; rest.moveNext();) {
      count++;
    }
    return count;
  }

  bool get isEmpty => !iterator.moveNext();
  bool get isNotEmpty => !isEmpty;

  bool contains(Object? element) {
    for (final own in this) {
      if (own == element) return true;
    }
    return false;
  }

  void forEach(void Function(E element) action) {
    for (final element in this) {
      action(element);
    }
  }

  E reduce(E Function(E value, E element) combine) {
    final rest = iterator;
    if (!rest.moveNext()) throw noElement();
    var value = rest.current;
    while (rest.moveNext()) {
      value = combine(value, rest.current);
    }
    return value;
  }

  T fold<T>(T initialValue, T Function(T previousValue, E element) combine) {
    var value = initialValue;
    for (final element in this) {
      value = combine(value, element);
    }
    return value;
  }

  bool every(bool Function(E element) test) {
    for (final element in this) {
      if (!test(element)) return false;
    }
    return true;
  }

  bool any(bool Function(E element) test) {
    for (final element in this) {
      if (test(element)) return true;
    }
    return false;
  }

  String join([String separator = '']) {
    final rest = iterator;
    if (!rest.moveNext()) return '';
    final first = rest.current.toString();
    if (!rest.moveNext()) return first;
    final out = StringBuffer(first);
    do {
      out.write(separator);
      out.write(rest.current);
    } while (rest.moveNext());
    return out.toString();
  }

  E get first {
    final rest = iterator;
    return rest.moveNext() ? rest.current : throw noElement();
  }

  E get last {
    final rest = iterator;
    if (!rest.moveNext()) throw noElement();
    var element = rest.current;
    while (rest.moveNext()) {
      element = rest.current;
    }
    return element;
  }

  E get single {
    final rest = iterator;
    if (!rest.moveNext()) throw noElement();
    final element = rest.current;
    if (rest.moveNext()) throw tooMany();
    return element;
  }

  E firstWhere(bool Function(E element) test, {E Function()? orElse}) {
    for (final element in this) {
      if (test(element)) return element;
    }
    return orElse == null ? throw noElement() : orElse();
  }

  E lastWhere(bool Function(E element) test, {E Function()? orElse}) {
    final rest = iterator;
    while (rest.moveNext()) {
      var found = rest.current;
      if (!test(found)) continue;
      while (rest.moveNext()) {
        final element = rest.current;
        if (test(element)) found = element;
      }
      return found;
    }
    return orElse == null ? throw noElement() : orElse();
  }

  E singleWhere(bool Function(E element) test, {E Function()? orElse}) {
    final rest = iterator;
    while (rest.moveNext()) {
      final found = rest.current;
      if (!test(found)) continue;
      while (rest.moveNext()) {
        if (test(rest.current)) throw tooMany();
      }
      return found;
    }
    return orElse == null ? throw noElement() : orElse();
  }

  E elementAt(int index) {
    RangeError.checkNotNegative(index, 'index');
    final rest = iterator;
    var left = index;
    for (; rest.moveNext(); left--) {
      if (left == 0) return rest.current;
    }
    throw IndexError.withLength(index, index - left, indexable: this);
  }

  String toString() => shortText(this, '(', ')');
}
