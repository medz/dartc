part of 'collection.dart';

/// A map whose order is not specified. It is in fact a [LinkedHashMap], which
/// takes no more time or memory.
abstract final class HashMap<K, V> implements Map<K, V> {
  factory({
    bool Function(K, K)? equals,
    int Function(K)? hashCode,
    bool Function(dynamic)? isValidKey,
  }) => _HashMap<K, V>(CustomKeys.choose<K>(equals, hashCode, isValidKey));
  factory identity() => _HashMap<K, V>(IdenticalKeys());
  factory from(Map<dynamic, dynamic> other) =>
      _HashMap<K, V>(EqualKeys())..fillFrom(other);
  factory of(Map<K, V> other) => _HashMap<K, V>(EqualKeys())..addAll(other);
  factory fromIterable(
    Iterable iterable, {
    K Function(dynamic element)? key,
    V Function(dynamic element)? value,
  }) => _HashMap<K, V>(EqualKeys())..fillFromEach(iterable, key, value);
  factory fromIterables(Iterable<K> keys, Iterable<V> values) =>
      _HashMap<K, V>(EqualKeys())..fillFromPairs(keys, values);
  factory fromEntries(Iterable<MapEntry<K, V>> entries) =>
      _HashMap<K, V>(EqualKeys())..addEntries(entries);
}

/// Both public hash maps, and what a map literal creates.
final class _HashMap<K, V>(super.keying)
    extends HashedMap<K, V>
    implements LinkedHashMap<K, V>, HashMap<K, V>;
