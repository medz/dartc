part of 'collection.dart';

/// A map in the order in which its keys were added.
abstract final class LinkedHashMap<K, V> implements Map<K, V> {
  factory({
    bool Function(K, K)? equals,
    int Function(K)? hashCode,
    bool Function(dynamic)? isValidKey,
  }) => _HashMap<K, V>(CustomKeys.choose<K>(equals, hashCode, isValidKey));
  factory identity() => _HashMap<K, V>(IdenticalKeys<K>());
  factory from(Map<dynamic, dynamic> other) =>
      _HashMap<K, V>(EqualKeys<K>())..fillFrom(other);
  factory of(Map<K, V> other) => _HashMap<K, V>(EqualKeys<K>())..addAll(other);
  factory fromIterable(
    Iterable iterable, {
    K Function(dynamic element)? key,
    V Function(dynamic element)? value,
  }) => _HashMap<K, V>(EqualKeys<K>())..fillFromEach(iterable, key, value);
  factory fromIterables(Iterable<K> keys, Iterable<V> values) =>
      _HashMap<K, V>(EqualKeys<K>())..fillFromPairs(keys, values);
  factory fromEntries(Iterable<MapEntry<K, V>> entries) =>
      _HashMap<K, V>(EqualKeys<K>())..addEntries(entries);
}
