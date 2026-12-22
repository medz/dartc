part of 'iterables.dart';

/// What the constructors of the maps have in common.
extension MapFilling<K, V> on Map<K, V> {
  /// Adds entries whose types are not known.
  void fillFrom(Map<Object?, Object?> other) =>
      other.forEach((key, value) => this[key as K] = value as V);

  /// Adds the [key] and the [value] of each element, or the element itself.
  void fillFromEach(
    Iterable<Object?> elements,
    K Function(dynamic element)? key,
    V Function(dynamic element)? value,
  ) {
    for (final element in elements) {
      final ofElement = key == null ? element as K : key(element);
      this[ofElement] = value == null ? element as V : value(element);
    }
  }

  void fillFromPairs(Iterable<K> keys, Iterable<V> values) {
    final rest = values.iterator;
    for (final key in keys) {
      if (!rest.moveNext()) throw _unequal();
      this[key] = rest.current;
    }
    if (rest.moveNext()) throw _unequal();
  }
}

ArgumentError _unequal() =>
    ArgumentError('The keys and the values must be equally many');

extension ElementFilling<E> on Set<E> {
  /// Adds elements whose types are not known.
  void addEach(Iterable<Object?> elements) {
    for (final element in elements) {
      add(element as E);
    }
  }
}
