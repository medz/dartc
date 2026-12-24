part of 'collection.dart';

/// A set whose order is not specified. It is in fact a [LinkedHashSet].
abstract final class HashSet<E> implements Set<E> {
  factory({
    bool Function(E, E)? equals,
    int Function(E)? hashCode,
    bool Function(dynamic)? isValidKey,
  }) => _HashSet<E>(CustomKeys.choose<E>(equals, hashCode, isValidKey));
  factory identity() => _HashSet<E>(const IdenticalKeys());
  factory from(Iterable<dynamic> elements) => _HashSet<E>()..addEach(elements);
  factory of(Iterable<E> elements) => _HashSet<E>()..addAll(elements);

  @override
  Iterator<E> get iterator;
}

/// Both public hash sets, and what a set literal creates.
final class _HashSet<E>([super.keying = const EqualKeys()])
    extends HashedSet<E>
    implements LinkedHashSet<E>, HashSet<E>;
