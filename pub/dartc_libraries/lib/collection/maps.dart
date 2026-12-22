part of 'collection.dart';

abstract mixin class const MapBase<K, V>() implements Map<K, V> {
  @override
  Iterable<K> get keys;
  @override
  V? operator [](Object? key);
  @override
  operator []=(K key, V value);
  @override
  V? remove(Object? key);
  @override
  void clear();
  @override
  external Map<RK, RV> cast<RK, RV>();
  @override
  external void forEach(void Function(K key, V value) action);
  @override
  external void addAll(Map<K, V> other);
  @override
  external bool containsValue(Object? value);
  @override
  external V putIfAbsent(K key, V Function() ifAbsent);
  @override
  external V update(
    K key,
    V Function(V value) update, {
    V Function()? ifAbsent,
  });
  @override
  external void updateAll(V Function(K key, V value) update);
  @override
  external Iterable<MapEntry<K, V>> get entries;
  @override
  external Map<K2, V2> map<K2, V2>(
    MapEntry<K2, V2> Function(K key, V value) transform,
  );
  @override
  external void addEntries(Iterable<MapEntry<K, V>> newEntries);
  @override
  external void removeWhere(bool Function(K key, V value) test);
  @override
  external bool containsKey(Object? key);
  @override
  external int get length;
  @override
  external bool get isEmpty;
  @override
  external bool get isNotEmpty;
  @override
  external Iterable<V> get values;
  @override
  external String toString();
  external static String mapToString(Map<Object?, Object?> m);
}

typedef MapMixin<K, V> = MapBase<K, V>;

abstract class UnmodifiableMapBase<K, V> = MapBase<K, V>
    with _UnmodifiableMapMixin<K, V>;

mixin _UnmodifiableMapMixin<K, V> implements Map<K, V> {
  @override
  external void operator []=(K key, V value);
  @override
  external void addAll(Map<K, V> other);
  @override
  external void addEntries(Iterable<MapEntry<K, V>> entries);
  @override
  external void clear();
  @override
  external V? remove(Object? key);
  @override
  external void removeWhere(bool Function(K key, V value) test);
  @override
  external V putIfAbsent(K key, V Function() ifAbsent);
  @override
  external V update(
    K key,
    V Function(V value) update, {
    V Function()? ifAbsent,
  });
  @override
  external void updateAll(V Function(K key, V value) update);
}

class MapView<K, V> implements Map<K, V> {
  external const new(Map<K, V> map);
  @override
  external Map<RK, RV> cast<RK, RV>();
  @override
  external V? operator [](Object? key);
  @override
  external void operator []=(K key, V value);
  @override
  external void addAll(Map<K, V> other);
  @override
  external void clear();
  @override
  external V putIfAbsent(K key, V Function() ifAbsent);
  @override
  external bool containsKey(Object? key);
  @override
  external bool containsValue(Object? value);
  @override
  external void forEach(void Function(K key, V value) action);
  @override
  external bool get isEmpty;
  @override
  external bool get isNotEmpty;
  @override
  external int get length;
  @override
  external Iterable<K> get keys;
  @override
  external V? remove(Object? key);
  @override
  external String toString();
  @override
  external Iterable<V> get values;
  @override
  external Iterable<MapEntry<K, V>> get entries;
  @override
  external void addEntries(Iterable<MapEntry<K, V>> entries);
  @override
  external Map<K2, V2> map<K2, V2>(
    MapEntry<K2, V2> Function(K key, V value) transform,
  );
  @override
  external V update(
    K key,
    V Function(V value) update, {
    V Function()? ifAbsent,
  });
  @override
  external void updateAll(V Function(K key, V value) update);
  @override
  external void removeWhere(bool Function(K key, V value) test);
}

class UnmodifiableMapView<K, V> extends MapView<K, V>
    with _UnmodifiableMapMixin<K, V> {
  external new(Map<K, V> map);
  @override
  external Map<RK, RV> cast<RK, RV>();
}
