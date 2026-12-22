part of 'collection.dart';

abstract interface class Queue<E> implements Iterable<E> {
  external factory();
  external factory from(Iterable elements);
  external factory of(Iterable<E> elements);
  external static Queue<T> castFrom<S, T>(Queue<S> source);
  @override
  Queue<R> cast<R>();
  E removeFirst();
  E removeLast();
  void addFirst(E value);
  void addLast(E value);
  void add(E value);
  bool remove(Object? value);
  void addAll(Iterable<E> iterable);
  void removeWhere(bool Function(E element) test);
  void retainWhere(bool Function(E element) test);
  void clear();
}

final class DoubleLinkedQueue<E> extends Iterable<E> implements Queue<E> {
  external new();
  external factory from(Iterable<dynamic> elements);
  external factory of(Iterable<E> elements);
  @override
  external Queue<R> cast<R>();
  @override
  external int get length;
  @override
  external void addLast(E value);
  @override
  external void addFirst(E value);
  @override
  external void add(E value);
  @override
  external void addAll(Iterable<E> iterable);
  @override
  external E removeLast();
  @override
  external E removeFirst();
  @override
  external bool remove(Object? o);
  @override
  external void removeWhere(bool Function(E element) test);
  @override
  external void retainWhere(bool Function(E element) test);
  @override
  external E get first;
  @override
  external E get last;
  @override
  external E get single;
  external DoubleLinkedQueueEntry<E>? firstEntry();
  external DoubleLinkedQueueEntry<E>? lastEntry();
  @override
  external bool get isEmpty;
  @override
  external void clear();
  external void forEachEntry(
    void Function(DoubleLinkedQueueEntry<E> element) action,
  );
  @override
  external Iterator<E> get iterator;
  @override
  external String toString();
}

final class ListQueue<E> extends Iterable<E> implements Queue<E> {
  external new([int? initialCapacity]);
  external factory from(Iterable<dynamic> elements);
  external factory of(Iterable<E> elements);
  @override
  external Queue<R> cast<R>();
  @override
  external Iterator<E> get iterator;
  @override
  external void forEach(void Function(E element) action);
  @override
  external bool get isEmpty;
  @override
  external int get length;
  @override
  external E get first;
  @override
  external E get last;
  @override
  external E get single;
  @override
  external E elementAt(int index);
  @override
  external List<E> toList({bool growable = true});
  @override
  external void add(E value);
  @override
  external void addAll(Iterable<E> elements);
  @override
  external bool remove(Object? value);
  @override
  external void removeWhere(bool Function(E element) test);
  @override
  external void retainWhere(bool Function(E element) test);
  @override
  external void clear();
  @override
  external String toString();
  @override
  external void addLast(E value);
  @override
  external void addFirst(E value);
  @override
  external E removeFirst();
  @override
  external E removeLast();
}

/// One element of a [DoubleLinkedQueue], through which it can be changed.
class DoubleLinkedQueueEntry<E> {
  external new(E element);
  external E get element;
  external set element(E value);
  external void append(E e);
  external void prepend(E e);
  external E remove();
  external DoubleLinkedQueueEntry<E>? previousEntry();
  external DoubleLinkedQueueEntry<E>? nextEntry();
}
