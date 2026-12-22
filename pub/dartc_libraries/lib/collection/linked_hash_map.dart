part of 'collection.dart';

abstract final class LinkedHashMap<K, V> implements Map<K, V> {
  external factory({
    bool Function(K, K)? equals,
    int Function(K)? hashCode,
    bool Function(dynamic)? isValidKey,
  });
  external factory identity();
  external factory from(Map<dynamic, dynamic> other);
  external factory of(Map<K, V> other);
  external factory fromIterable(
    Iterable iterable, {
    K Function(dynamic element)? key,
    V Function(dynamic element)? value,
  });
  external factory fromIterables(Iterable<K> keys, Iterable<V> values);
  external factory fromEntries(Iterable<MapEntry<K, V>> entries);
}
