part of 'collection.dart';

/// A [Map] over `keys`, `[]`, `[]=`, `remove` and `clear`.
abstract mixin class const MapBase<K, V>() implements Map<K, V> {
  /// Handles a map that holds itself.
  static String mapToString(Map<Object?, Object?> m) => mapText(m);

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
  int get length => keys.length;
  @override
  bool get isEmpty => keys.isEmpty;
  @override
  bool get isNotEmpty => !isEmpty;
  @override
  Iterable<V> get values => MappedIterable<K, V>(keys, (key) => this[key] as V);
  @override
  Iterable<MapEntry<K, V>> get entries => MappedIterable<K, MapEntry<K, V>>(
    keys,
    (key) => MapEntry<K, V>(key, this[key] as V),
  );
  @override
  bool containsKey(Object? key) => keys.contains(key);
  @override
  bool containsValue(Object? value) => values.contains(value);

  @override
  void forEach(void Function(K key, V value) action) {
    for (final key in keys) {
      action(key, this[key] as V);
    }
  }

  @override
  void addAll(Map<K, V> other) =>
      other.forEach((key, value) => this[key] = value);

  @override
  void addEntries(Iterable<MapEntry<K, V>> newEntries) {
    for (final entry in newEntries) {
      this[entry.key] = entry.value;
    }
  }

  @override
  V putIfAbsent(K key, V Function() ifAbsent) {
    final value = this[key];
    if (value != null || containsKey(key)) return value as V;
    return this[key] = ifAbsent();
  }

  @override
  V update(K key, V Function(V value) update, {V Function()? ifAbsent}) {
    final value = this[key];
    if (value != null || containsKey(key)) {
      return this[key] = update(value as V);
    }
    if (ifAbsent == null) throw absentKey(key);
    return this[key] = ifAbsent();
  }

  @override
  void updateAll(V Function(K key, V value) update) {
    for (final key in keys) {
      this[key] = update(key, this[key] as V);
    }
  }

  @override
  void removeWhere(bool Function(K key, V value) test) {
    final gone = <K>[];
    forEach((key, value) {
      if (test(key, value)) gone.add(key);
    });
    gone.forEach(remove);
  }

  @override
  Map<K2, V2> map<K2, V2>(MapEntry<K2, V2> Function(K key, V value) transform) {
    final result = <K2, V2>{};
    forEach((key, value) {
      final entry = transform(key, value);
      result[entry.key] = entry.value;
    });
    return result;
  }

  @override
  Map<RK, RV> cast<RK, RV>() => Map.castFrom<K, V, RK, RV>(this);
  @override
  String toString() => mapToString(this);
}

typedef MapMixin<K, V> = MapBase<K, V>;

abstract class UnmodifiableMapBase<K, V> = MapBase<K, V>
    with UnmodifiableEntries<K, V>;

/// Hands every operation to another map.
class const MapView<K, V>(Map<K, V> map) implements Map<K, V> {
  final Map<K, V> _map = map;

  @override
  Map<RK, RV> cast<RK, RV>() => _map.cast<RK, RV>();
  @override
  V? operator [](Object? key) => _map[key];
  @override
  void operator []=(K key, V value) => _map[key] = value;
  @override
  void addAll(Map<K, V> other) => _map.addAll(other);
  @override
  void clear() => _map.clear();
  @override
  V putIfAbsent(K key, V Function() ifAbsent) =>
      _map.putIfAbsent(key, ifAbsent);
  @override
  bool containsKey(Object? key) => _map.containsKey(key);
  @override
  bool containsValue(Object? value) => _map.containsValue(value);
  @override
  void forEach(void Function(K key, V value) action) => _map.forEach(action);
  @override
  bool get isEmpty => _map.isEmpty;
  @override
  bool get isNotEmpty => _map.isNotEmpty;
  @override
  int get length => _map.length;
  @override
  Iterable<K> get keys => _map.keys;
  @override
  V? remove(Object? key) => _map.remove(key);
  @override
  String toString() => _map.toString();
  @override
  Iterable<V> get values => _map.values;
  @override
  Iterable<MapEntry<K, V>> get entries => _map.entries;
  @override
  void addEntries(Iterable<MapEntry<K, V>> entries) => _map.addEntries(entries);
  @override
  Map<K2, V2> map<K2, V2>(
    MapEntry<K2, V2> Function(K key, V value) transform,
  ) => _map.map<K2, V2>(transform);
  @override
  V update(K key, V Function(V value) update, {V Function()? ifAbsent}) =>
      _map.update(key, update, ifAbsent: ifAbsent);
  @override
  void updateAll(V Function(K key, V value) update) => _map.updateAll(update);
  @override
  void removeWhere(bool Function(K key, V value) test) =>
      _map.removeWhere(test);
}

class UnmodifiableMapView<K, V>(super.map)
    extends MapView<K, V>
    with UnmodifiableEntries<K, V> {
  @override
  Map<RK, RV> cast<RK, RV>() =>
      UnmodifiableMapView<RK, RV>(_map.cast<RK, RV>());
}
