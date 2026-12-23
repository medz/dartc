// Copyright (c) 2014, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Base implementations of [Set].
part of "dart:collection";

/// Base implementation of [Set].
///
/// This class provides a base implementation of a `Set` that depends only
/// on the abstract members: [add], [contains], [lookup], [remove],
/// [iterator], [length] and [toSet].
///
/// Some of the methods assume that `toSet` creates a modifiable set.
/// If using this base class for an unmodifiable set,
/// where `toSet` should return an unmodifiable set,
/// it's necessary to reimplement
/// [retainAll], [union], [intersection] and [difference].
///
/// Implementations of `Set` using this base should consider also implementing
/// `clear` in constant time. The default implementation works by removing every
/// element.
abstract mixin class SetBase<E> implements Set<E> {
  // This class reimplements all of [IterableMixin].
  // If/when Dart mixins get more powerful, we should just create a single
  // Mixin class from IterableMixin and the new methods of this class.
  const SetBase();

  bool add(E value);

  bool contains(Object? element);

  E? lookup(Object? element);

  bool remove(Object? value);

  Iterator<E> get iterator;

  Set<E> toSet();

  int get length;

  external bool get isEmpty ;

  external bool get isNotEmpty ;

  external Set<R> cast<R>() ;
  external Iterable<E> followedBy(Iterable<E> other) ;


  external Iterable<T> whereType<T>() ;

  external void clear() ;



  external void addAll(Iterable<E> elements) ;



  external void removeAll(Iterable<Object?> elements) ;



  external void retainAll(Iterable<Object?> elements) ;









  external void removeWhere(bool test(E element)) ;







  external void retainWhere(bool test(E element)) ;







  external bool containsAll(Iterable<Object?> other) ;






  external Set<E> union(Set<E> other) ;



  external Set<E> intersection(Set<Object?> other) ;







  external Set<E> difference(Set<Object?> other) ;







  external List<E> toList({bool growable = true}) ;


  external Iterable<T> map<T>(T f(E element)) ;


  external E get single ;







  external String toString() ;

  // Copied from Iterable.
  // Should be inherited if we had multi-level mixins.

  external Iterable<E> where(bool f(E element)) ;

  external Iterable<T> expand<T>(Iterable<T> f(E element)) ;


  external void forEach(void f(E element)) ;



  external E reduce(E combine(E value, E element)) ;











  external T fold<T>(T initialValue, T combine(T previousValue, E element)) ;





  external bool every(bool f(E element)) ;






  external String join([String separator = ""]) ;




















  external bool any(bool test(E element)) ;






  external Iterable<E> take(int n) ;



  external Iterable<E> takeWhile(bool test(E value)) ;



  external Iterable<E> skip(int n) ;



  external Iterable<E> skipWhile(bool test(E value)) ;



  external E get first ;







  external E get last ;











  external E firstWhere(bool test(E value), {E Function()? orElse}) ;







  external E lastWhere(bool test(E value), {E Function()? orElse}) ;
















  external E singleWhere(bool test(E value), {E Function()? orElse}) ;















  external E elementAt(int index) ;















  /// Converts a [Set] to a [String].
  ///
  /// Converts [set] to a string by converting each element to a string (by
  /// calling [Object.toString]), joining them with ", ", and wrapping the
  /// result in "{" and "}".
  ///
  /// Handles circular references where converting one of the elements
  /// to a string ends up converting [set] to a string again.
  external static String setToString(Set set) ;

}

/// Mixin implementation of [Set].
///
/// This class provides a base implementation of a `Set` that depends only
/// on the abstract members: [add], [contains], [lookup], [remove],
/// [iterator], [length] and [toSet].
///
/// Some of the methods assume that `toSet` creates a modifiable set.
/// If using this mixin for an unmodifiable set,
/// where `toSet` should return an unmodifiable set,
/// it's necessary to reimplement
/// [retainAll], [union], [intersection] and [difference].
///
/// Implementations of `Set` using this mixin should consider also implementing
/// `clear` in constant time. The default implementation works by removing every
/// element.
// TODO: @Deprecated("Use SetBase instead")
// Longer term: Deprecate `Set` unnamed constructor, to allow using `Set`
// as skeleton class and replace `SetBase`.
typedef SetMixin<E> = SetBase<E>;

/// Common internal implementation of some [Set] methods.
abstract class _SetBase<E> extends SetBase<E> {
  // The following two methods override the ones in SetBase.
  // It's possible to be more efficient if we have a way to create an empty
  // set of the correct type.
  const _SetBase();





  external Set<R> cast<R>() ;

  external Set<E> difference(Set<Object?> other) ;







  external Set<E> intersection(Set<Object?> other) ;







  // Subclasses can optimize this further.
  external Set<E> toSet() ;
}

mixin _UnmodifiableSetMixin<E> implements Set<E> {




  /// This operation is not supported by an unmodifiable set.
  external bool add(E value) ;

  /// This operation is not supported by an unmodifiable set.
  external void clear() ;

  /// This operation is not supported by an unmodifiable set.
  external void addAll(Iterable<E> elements) ;

  /// This operation is not supported by an unmodifiable set.
  external void removeAll(Iterable<Object?> elements) ;

  /// This operation is not supported by an unmodifiable set.
  external void retainAll(Iterable<Object?> elements) ;

  /// This operation is not supported by an unmodifiable set.
  external void removeWhere(bool test(E element)) ;

  /// This operation is not supported by an unmodifiable set.
  external void retainWhere(bool test(E element)) ;

  /// This operation is not supported by an unmodifiable set.
  external bool remove(Object? value) ;
}

/// Class used to implement const sets.
class _UnmodifiableSet<E> extends _SetBase<E> with _UnmodifiableSetMixin<E> {
  final Map<E, Null> _map;

  const _UnmodifiableSet(this._map);





  // Lookups use map methods.

  external bool contains(Object? element) ;

  external Iterator<E> get iterator ;

  external int get length ;

  external E? lookup(Object? element) ;





}

/// An unmodifiable [Set] view of another [Set].
///
/// Methods that could change the set, such as [add] and [remove],
/// must not be called.
///
/// ```dart
/// final baseSet = <String>{'Mars', 'Mercury', 'Earth', 'Venus'};
/// final unmodifiableSetView = UnmodifiableSetView(baseSet);
///
/// // Remove an element from the original set.
/// baseSet.remove('Venus');
/// print(unmodifiableSetView); // {Mars, Mercury, Earth}
///
/// unmodifiableSetView.remove('Earth'); // Throws.
/// ```
class UnmodifiableSetView<E> extends SetBase<E> with _UnmodifiableSetMixin<E> {


  /// Creates an [UnmodifiableSetView] of [source].
  UnmodifiableSetView(Set<E> source) ;

  external bool contains(Object? element) ;

  external E? lookup(Object? element) ;

  external int get length ;

  external Iterator<E> get iterator ;

  external Set<E> toSet() ;
}
