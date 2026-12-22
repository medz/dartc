part of 'collection.dart';

abstract final class LinkedHashSet<E> implements Set<E> {
  external factory({
    bool Function(E, E)? equals,
    int Function(E)? hashCode,
    bool Function(dynamic)? isValidKey,
  });
  external factory identity();
  external factory from(Iterable<dynamic> elements);
  external factory of(Iterable<E> elements);
  @override
  void forEach(void Function(E element) action);
  @override
  Iterator<E> get iterator;
}
