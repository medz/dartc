// Copyright (c) 2012, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:_internal";

// Casting wrappers for collection classes.

abstract class _CastIterableBase<S, T> extends Iterable<T> {


  external Iterator<T> get iterator ;

  // The following members use the default implementation on the
  // throwing iterator. These are all operations that have no more efficient
  // implementation than visiting every element in order,
  // or that has no more efficient way to get the correct type (toList, toSet).
  //
  // * map
  // * where
  // * expand
  // * forEach
  // * reduce
  // * fold
  // * every
  // * any
  // * join
  // * toList
  // * toSet
  // * skipWhile
  // * takeWhile
  // * firstWhere
  // * singleWhere

  external int get length ;
  external bool get isEmpty ;
  external bool get isNotEmpty ;

  external Iterable<T> skip(int count) ;
  external Iterable<T> take(int count) ;

  external T elementAt(int index) ;
  external T get first ;
  external T get last ;
  external T get single ;

  external bool contains(Object? other) ;

  // Might be implemented by testing backwards from the end,
  // so use the _source's implementation.
  external T lastWhere(bool test(T element), {T Function()? orElse}) ;





  external String toString() ;
}

class CastIterator<S, T> implements Iterator<T> {
  Iterator<S> _source;
  CastIterator(this._source);
  external bool moveNext() ;
  external T get current ;
}

class CastIterable<S, T> extends _CastIterableBase<S, T> {
  final Iterable<S> _source;

  CastIterable._(this._source);

  factory CastIterable(Iterable<S> source) ;






  external Iterable<R> cast<R>() ;
}

class _EfficientLengthCastIterable<S, T> extends CastIterable<S, T>
    implements EfficientLengthIterable<T>, HideEfficientLengthIterable<T> {
  _EfficientLengthCastIterable(EfficientLengthIterable<S> source)
    ;
}

abstract class _CastListBase<S, T> extends _CastIterableBase<S, T>
    with ListMixin<T> {


  // Using the default implementation from ListMixin:
  // * reversed
  // * shuffle
  // * indexOf
  // * lastIndexOf
  // * clear
  // * sublist
  // * asMap

  external T operator [](int index) ;

  external void operator []=(int index, T value) ;



  external void set length(int length) ;



  external void add(T value) ;



  external void addAll(Iterable<T> values) ;



  external void sort([int Function(T v1, T v2)? compare]) ;





  external void shuffle([Random? random]) ;



  external void insert(int index, T element) ;



  external void insertAll(int index, Iterable<T> elements) ;



  external void setAll(int index, Iterable<T> elements) ;



  external bool remove(Object? value) ;

  external T removeAt(int index) ;

  external T removeLast() ;

  external void removeWhere(bool test(T element)) ;



  external void retainWhere(bool test(T element)) ;



  external Iterable<T> getRange(int start, int end) ;


  external void setRange(int start, int end, Iterable<T> iterable, [int skipCount = 0]) ;



  external void removeRange(int start, int end) ;



  external void fillRange(int start, int end, [T? fillValue]) ;



  external void replaceRange(int start, int end, Iterable<T> replacement) ;


}

class CastList<S, T> extends _CastListBase<S, T> {
  final List<S> _source;
  CastList(this._source);

  external List<R> cast<R>() ;
}

class CastSet<S, T> extends _CastIterableBase<S, T> implements Set<T> {
  final Set<S> _source;

  /// Creates a new empty set of the same *kind* as [_source],
  /// but with `<R>` as type argument.
  /// Used by [toSet] and [union].
  final Set<R> Function<R>()? _emptySet;

  CastSet(this._source, this._emptySet);

  external Set<R> cast<R>() ;
  external bool add(T value) ;

  external void addAll(Iterable<T> elements) ;



  external bool remove(Object? object) ;

  external void removeAll(Iterable<Object?> objects) ;



  external void retainAll(Iterable<Object?> objects) ;



  external void removeWhere(bool test(T element)) ;



  external void retainWhere(bool test(T element)) ;



  external bool containsAll(Iterable<Object?> objects) ;

  external Set<T> intersection(Set<Object?> other) ;




  external Set<T> difference(Set<Object?> other) ;














  external Set<T> union(Set<T> other) ;

  external void clear() ;










  external Set<T> toSet() ;

  external T? lookup(Object? key) ;
}

class CastMap<SK, SV, K, V> extends MapBase<K, V> {
  final Map<SK, SV> _source;

  CastMap(this._source);

  external Map<RK, RV> cast<RK, RV>() ;

  external bool containsValue(Object? value) ;

  external bool containsKey(Object? key) ;

  external V? operator [](Object? key) ;

  external void operator []=(K key, V value) ;



  external V putIfAbsent(K key, V Function() ifAbsent) ;


  external void addAll(Map<K, V> other) ;



  external V? remove(Object? key) ;

  external void clear() ;



  external void forEach(void f(K key, V value)) ;





  external Iterable<K> get keys ;

  external Iterable<V> get values ;

  external int get length ;

  external bool get isEmpty ;

  external bool get isNotEmpty ;

  external V update(K key, V update(V value), {V Function()? ifAbsent}) ;







  external void updateAll(V update(K key, V value)) ;



  external Iterable<MapEntry<K, V>> get entries ;





  external void addEntries(Iterable<MapEntry<K, V>> entries) ;





  external void removeWhere(bool test(K key, V value)) ;


}

class CastQueue<S, T> extends _CastIterableBase<S, T> implements Queue<T> {
  final Queue<S> _source;
  CastQueue(this._source);
  external Queue<R> cast<R>() ;

  external T removeFirst() ;
  external T removeLast() ;

  external void add(T value) ;



  external void addFirst(T value) ;



  external void addLast(T value) ;



  external bool remove(Object? other) ;
  external void addAll(Iterable<T> elements) ;



  external void removeWhere(bool test(T element)) ;



  external void retainWhere(bool test(T element)) ;



  external void clear() ;


}
