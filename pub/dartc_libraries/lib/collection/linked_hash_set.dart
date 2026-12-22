part of 'collection.dart';

/// A set in the order in which its elements were added.
abstract final class LinkedHashSet<E> implements Set<E> {
  factory({
    bool Function(E, E)? equals,
    int Function(E)? hashCode,
    bool Function(dynamic)? isValidKey,
  }) => _HashSet<E>(CustomKeys.choose<E>(equals, hashCode, isValidKey));
  factory identity() => _HashSet<E>(IdenticalKeys<E>());
  factory from(Iterable<dynamic> elements) =>
      _HashSet<E>(EqualKeys<E>())..addEach(elements);
  factory of(Iterable<E> elements) =>
      _HashSet<E>(EqualKeys<E>())..addAll(elements);

  @override
  void forEach(void Function(E element) action);
  @override
  Iterator<E> get iterator;
}
