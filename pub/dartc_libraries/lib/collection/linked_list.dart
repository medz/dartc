part of 'collection.dart';

base class LinkedList<E extends LinkedListEntry<E>> extends Iterable<E> {
  external new();
  external void addFirst(E entry);
  external void add(E entry);
  external void addAll(Iterable<E> entries);
  external bool remove(E entry);
  @override
  external bool contains(Object? element);
  @override
  external Iterator<E> get iterator;
  @override
  external int get length;
  external void clear();
  @override
  external E get first;
  @override
  external E get last;
  @override
  external E get single;
  @override
  external void forEach(void Function(E entry) action);
  @override
  external bool get isEmpty;
}

abstract base mixin class LinkedListEntry<E extends LinkedListEntry<E>>() {
  external LinkedList<E>? get list;
  external void unlink();
  external E? get next;
  external E? get previous;
  external void insertAfter(E entry);
  external void insertBefore(E entry);
}
