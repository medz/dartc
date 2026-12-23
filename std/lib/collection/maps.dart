// Copyright (c) 2012, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:collection";

/// Base class for implementing a [Map].
///
/// This class has a basic implementation of all but five of the members of
/// [Map].
/// A basic `Map` class can be implemented by extending this class and
/// implementing `keys`, `operator[]`, `operator[]=`, `remove` and `clear`.
/// The remaining operations are implemented in terms of these five.
///
/// The `keys` iterable should have efficient [Iterable.length] and
/// [Iterable.contains] operations, and it should catch concurrent modifications
/// of the keys while iterating.
///
/// A more efficient implementation is usually possible by overriding
/// some of the other members as well.
abstract mixin class MapBase<K, V> implements Map<K, V> {
  const MapBase();

  Iterable<K> get keys;
  V? operator [](Object? key);
  operator []=(K key, V value);
  V? remove(Object? key);
  // The `clear` operation should not be based on `remove`.
  // It should clear the map even if some keys are not equal to themselves.
  void clear();

  external Map<RK, RV> cast<RK, RV>() ;
  external void forEach(void action(K key, V value)) ;





  external void addAll(Map<K, V> other) ;





  external bool containsValue(Object? value) ;






  external V putIfAbsent(K key, V ifAbsent()) ;






  external V update(K key, V update(V value), {V Function()? ifAbsent}) ;









  external void updateAll(V update(K key, V value)) ;





  external Iterable<MapEntry<K, V>> get entries ;



  external Map<K2, V2> map<K2, V2>(MapEntry<K2, V2> transform(K key, V value)) ;








  external void addEntries(Iterable<MapEntry<K, V>> newEntries) ;





  external void removeWhere(bool test(K key, V value)) ;









  external bool containsKey(Object? key) ;
  external int get length ;
  external bool get isEmpty ;
  external bool get isNotEmpty ;
  external Iterable<V> get values ;
  external String toString() ;

  external static String mapToString(Map<Object?, Object?> m) ;









































































}

/// Mixin implementing a [Map].
///
/// This mixin has a basic implementation of all but five of the members of
/// [Map].
/// A basic `Map` class can be implemented by mixin in this class and
/// implementing `keys`, `operator[]`, `operator[]=`, `remove` and `clear`.
/// The remaining operations are implemented in terms of these five.
///
/// The `keys` iterable should have efficient [Iterable.length] and
/// [Iterable.contains] operations, and it should catch concurrent modifications
/// of the keys while iterating.
///
/// A more efficient implementation is usually possible by overriding
/// some of the other members as well.
// TODO: @Deprecated("Use MapBase instead")
// Longer term: Deprecate `Map` unnamed constructor, to allow using `Map`
// as skeleton class and replace `MapBase`.
typedef MapMixin<K, V> = MapBase<K, V>;

/// Basic implementation of an unmodifiable [Map].
///
/// This class has a basic implementation of all but two of the members of
/// an unmodifiable [Map].
/// A simple unmodifiable `Map` class can be implemented by extending this
/// class and implementing `keys` and `operator[]`.
///
/// Modifying operations throw when used.
/// The remaining non-modifying operations are implemented in terms of `keys`
/// and `operator[]`.
///
/// The `keys` iterable should have efficient [Iterable.length] and
/// [Iterable.contains] operations, and it should catch concurrent modifications
/// of the keys while iterating.
///
/// A more efficient implementation is usually possible by overriding
/// some of the other members as well.
abstract class UnmodifiableMapBase<K, V> = MapBase<K, V>
    with _UnmodifiableMapMixin<K, V>;

/// Implementation of [Map.values] based on the map and its [Map.keys] iterable.
///
/// Iterable that iterates over the values of a `Map`.
/// It accesses the values by iterating over the keys of the map, and using the
/// map's `operator[]` to lookup the keys.
class _MapBaseValueIterable<K, V> extends EfficientLengthIterable<V>
    implements HideEfficientLengthIterable<V> {
  final Map<K, V> _map;
  _MapBaseValueIterable(this._map);

  external int get length ;
  external bool get isEmpty ;
  external bool get isNotEmpty ;
  external V get first ;
  external V get single ;
  external V get last ;

  external Iterator<V> get iterator ;
}

/// Iterator created by [_MapBaseValueIterable].
///
/// Iterates over the values of a map by iterating its keys and lookup up the
/// values.
class _MapBaseValueIterator<K, V> implements Iterator<V> {

  final Map<K, V> _map;


  _MapBaseValueIterator(Map<K, V> map) ;

  external bool moveNext() ;








  external V get current ;
}

/// Mixin that overrides mutating map operations with implementations that
/// throw.
mixin _UnmodifiableMapMixin<K, V> implements Map<K, V> {
  /// This operation is not supported by an unmodifiable map.
  external void operator []=(K key, V value) ;



  /// This operation is not supported by an unmodifiable map.
  external void addAll(Map<K, V> other) ;



  /// This operation is not supported by an unmodifiable map.
  external void addEntries(Iterable<MapEntry<K, V>> entries) ;



  /// This operation is not supported by an unmodifiable map.
  external void clear() ;



  /// This operation is not supported by an unmodifiable map.
  external V? remove(Object? key) ;



  /// This operation is not supported by an unmodifiable map.
  external void removeWhere(bool test(K key, V value)) ;



  /// This operation is not supported by an unmodifiable map.
  external V putIfAbsent(K key, V ifAbsent()) ;



  /// This operation is not supported by an unmodifiable map.
  external V update(K key, V update(V value), {V Function()? ifAbsent}) ;



  /// This operation is not supported by an unmodifiable map.
  external void updateAll(V update(K key, V value)) ;


}

/// Wrapper around a class that implements [Map] that only exposes `Map`
/// members.
///
/// A simple wrapper that delegates all `Map` members to the map provided in the
/// constructor.
///
/// Base for delegating map implementations like [UnmodifiableMapView].
class MapView<K, V> implements Map<K, V> {
  final Map<K, V> _map;

  /// Creates a view which forwards operations to [map].
  const MapView(Map<K, V> map) : _map = map;

  external Map<RK, RV> cast<RK, RV>() ;
  external V? operator [](Object? key) ;
  external void operator []=(K key, V value) ;



  external void addAll(Map<K, V> other) ;



  external void clear() ;



  external V putIfAbsent(K key, V ifAbsent()) ;
  external bool containsKey(Object? key) ;
  external bool containsValue(Object? value) ;
  external void forEach(void action(K key, V value)) ;



  external bool get isEmpty ;
  external bool get isNotEmpty ;
  external int get length ;
  external Iterable<K> get keys ;
  external V? remove(Object? key) ;
  external String toString() ;
  external Iterable<V> get values ;

  external Iterable<MapEntry<K, V>> get entries ;

  external void addEntries(Iterable<MapEntry<K, V>> entries) ;



  external Map<K2, V2> map<K2, V2>(MapEntry<K2, V2> transform(K key, V value)) ;


  external V update(K key, V update(V value), {V Function()? ifAbsent}) ;


  external void updateAll(V update(K key, V value)) ;



  external void removeWhere(bool test(K key, V value)) ;


}

/// View of a [Map] that disallow modifying the map.
///
/// A wrapper around a `Map` that forwards all members to the map provided in
/// the constructor, except for operations that modify the map.
/// Modifying operations throw instead.
///
/// ```dart
/// final baseMap = <int, String>{1: 'Mars', 2: 'Mercury', 3: 'Venus'};
/// final unmodifiableMapView = UnmodifiableMapView(baseMap);
///
/// // Remove an entry from the original map.
/// baseMap.remove(3);
/// print(unmodifiableMapView); // {1: Mars, 2: Mercury}
///
/// unmodifiableMapView.remove(1); // Throws.
/// ```
class UnmodifiableMapView<K, V> extends MapView<K, V>
    with _UnmodifiableMapMixin<K, V> {
  UnmodifiableMapView(Map<K, V> map) ;

  external Map<RK, RV> cast<RK, RV>() ;

}
