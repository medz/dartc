// Copyright (c) 2011, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:_internal";

/**
 * Marker interface for [Iterable] subclasses that have an efficient
 * [length] implementation.
 */
abstract class EfficientLengthIterable<T> extends Iterable<T> {
  const EfficientLengthIterable();
  /**
   * Returns the number of elements in the iterable.
   *
   * This is an efficient operation that doesn't require iterating through
   * the elements.
   */
  int get length;
}

/// An interface which hides [EfficientLengthIterable] from upper bounds.
///
/// Every type which implements [EfficientLengthIterable] also implements
/// this interface, and they have the same *depth*, so it's impossible
/// for the upper-bound algorithm to get [EfficientLengthIterable]
/// as the result.
abstract interface class HideEfficientLengthIterable<T>
    implements Iterable<T> {}

/**
 * An [Iterable] for classes that have efficient [length] and [elementAt].
 *
 * All other methods are implemented in terms of [length] and [elementAt],
 * including [iterator].
 */
abstract class ListIterable<E> extends EfficientLengthIterable<E>
    implements HideEfficientLengthIterable<E> {
  int get length;
  E elementAt(int i);

  const ListIterable();

  external Iterator<E> get iterator ;

  external void forEach(void action(E element)) ;









  external bool get isEmpty ;

  external E get first ;




  external E get last ;




  external E get single ;





  external bool contains(Object? element) ;










  external bool every(bool test(E element)) ;










  external bool any(bool test(E element)) ;










  external E firstWhere(bool test(E element), {E Function()? orElse}) ;












  external E lastWhere(bool test(E element), {E Function()? orElse}) ;












  external E singleWhere(bool test(E element), {E Function()? orElse}) ;





















  external String join([String separator = ""]) ;




























  external Iterable<E> where(bool test(E element)) ;

  external Iterable<T> map<T>(T toElement(E element)) ;


  external E reduce(E combine(E value, E element)) ;












  external T fold<T>(T initialValue, T combine(T previousValue, E element)) ;











  external Iterable<E> skip(int count) ;

  external Iterable<E> skipWhile(bool test(E element)) ;

  external Iterable<E> take(int count) ;


  external Iterable<E> takeWhile(bool test(E element)) ;

  external List<E> toList({bool growable = true}) ;


  external Set<E> toSet() ;






}

base class SubListIterable<E> extends ListIterable<E> {
  final Iterable<E> _iterable; // Has efficient length and elementAt.
  final int _start;
  /** If null, represents the length of the iterable. */
  final int? _endOrLength;

  /// Returns `_iterable` for for internal code.
  external static Iterable<E> iterableOf<E>(SubListIterable<E> subListIterable) ;


  /// Returns `_start` for for internal code.
  external static int startOf<E>(SubListIterable<E> subListIterable) ;


  SubListIterable(this._iterable, this._start, this._endOrLength) ;























  external int get length ;









  external E elementAt(int index) ;












  external Iterable<E> skip(int count) ;









  external Iterable<E> take(int count) ;











  external List<E> toList({bool growable = true}) ;


















}

/**
 * An [Iterator] that iterates a list-like [Iterable].
 *
 * All iterations is done in terms of [Iterable.length] and
 * [Iterable.elementAt]. These operations are fast for list-like
 * iterables.
 */
class ListIterator<E> implements Iterator<E> {





  @pragma("wasm:prefer-inline")
  ListIterator(Iterable<E> iterable)


;

  @pragma("wasm:prefer-inline")
  external E get current ;

  @pragma("vm:prefer-inline")
  @pragma("wasm:prefer-inline")
  external bool moveNext() ;












}

typedef _Transformation<S, T> = T Function(S value);

class MappedIterable<S, T> extends Iterable<T> {
  final Iterable<S> _iterable;
  final _Transformation<S, T> _f;

  factory MappedIterable(Iterable<S> iterable, T function(S value)) ;






  MappedIterable._(this._iterable, this._f);

  external Iterator<T> get iterator ;

  // Length related functions are independent of the mapping.
  external int get length ;
  external bool get isEmpty ;

  // Index based lookup can be done before transforming.
  external T get first ;
  external T get last ;
  external T get single ;
  external T elementAt(int index) ;
}

class EfficientLengthMappedIterable<S, T> extends MappedIterable<S, T>
    implements EfficientLengthIterable<T>, HideEfficientLengthIterable<T> {
  EfficientLengthMappedIterable(Iterable<S> iterable, T function(S value))
    ;
}

class MappedIterator<S, T> implements Iterator<T> {

  final Iterator<S> _iterator;
  final _Transformation<S, T> _f;

  MappedIterator(this._iterator, this._f);

  external bool moveNext() ;








  external T get current ;
}

/**
 * Specialized alternative to [MappedIterable] for mapped [List]s.
 *
 * Expects efficient `length` and `elementAt` on the source iterable.
 */
base class MappedListIterable<S, T> extends ListIterable<T> {
  final Iterable<S> _source;
  final _Transformation<S, T> _f;

  MappedListIterable(this._source, this._f);

  external int get length ;
  external T elementAt(int index) ;
}

typedef _ElementPredicate<E> = bool Function(E element);

class WhereIterable<E> extends Iterable<E> {
  final Iterable<E> _iterable;
  final _ElementPredicate<E> _f;

  WhereIterable(this._iterable, this._f);

  external Iterator<E> get iterator ;

  // Specialization of [Iterable.map] to non-EfficientLengthIterable.
  external Iterable<T> map<T>(T toElement(E element)) ;

}

class WhereIterator<E> implements Iterator<E> {
  final Iterator<E> _iterator;
  final _ElementPredicate<E> _f;

  WhereIterator(this._iterator, this._f);

  external bool moveNext() ;








  external E get current ;
}

typedef _ExpandFunction<S, T> = Iterable<T> Function(S sourceElement);

class ExpandIterable<S, T> extends Iterable<T> {
  final Iterable<S> _iterable;
  final _ExpandFunction<S, T> _f;

  ExpandIterable(this._iterable, this._f);

  external Iterator<T> get iterator ;
}

class ExpandIterator<S, T> implements Iterator<T> {
  final Iterator<S> _iterator;
  final _ExpandFunction<S, T> _f;
  // Initialize _currentExpansion to an empty iterable. A null value
  // marks the end of iteration, and we don't want to call _f before
  // the first moveNext call.



  ExpandIterator(this._iterator, this._f);

  external T get current ;

  external bool moveNext() ;















}

class TakeIterable<E> extends Iterable<E> {
  final Iterable<E> _iterable;
  final int _takeCount;

  factory TakeIterable(Iterable<E> iterable, int takeCount) ;








  TakeIterable._(this._iterable, this._takeCount);

  external Iterator<E> get iterator ;


}

class EfficientLengthTakeIterable<E> extends TakeIterable<E>
    implements EfficientLengthIterable<E>, HideEfficientLengthIterable<E> {
  EfficientLengthTakeIterable(Iterable<E> iterable, int takeCount)
    ;

  external int get length ;




}

class TakeIterator<E> implements Iterator<E> {
  final Iterator<E> _iterator;
  int _remaining;

  TakeIterator(this._iterator, this._remaining) ;



  external bool moveNext() ;








  external E get current ;







}

class TakeWhileIterable<E> extends Iterable<E> {
  final Iterable<E> _iterable;
  final _ElementPredicate<E> _f;

  TakeWhileIterable(this._iterable, this._f);

  external Iterator<E> get iterator ;


}

class TakeWhileIterator<E> implements Iterator<E> {
  final Iterator<E> _iterator;
  final _ElementPredicate<E> _f;


  TakeWhileIterator(this._iterator, this._f);

  external bool moveNext() ;








  external E get current ;



}

class SkipIterable<E> extends Iterable<E> {
  final Iterable<E> _iterable;
  final int _skipCount;

  factory SkipIterable(Iterable<E> iterable, int count) ;






  SkipIterable._(this._iterable, this._skipCount);

  external Iterable<E> skip(int count) ;



  external Iterator<E> get iterator ;


}

class EfficientLengthSkipIterable<E> extends SkipIterable<E>
    implements EfficientLengthIterable<E>, HideEfficientLengthIterable<E> {
  factory EfficientLengthSkipIterable(Iterable<E> iterable, int count) ;



  EfficientLengthSkipIterable._(Iterable<E> iterable, int count)
    ;

  external int get length ;





  external Iterable<E> skip(int count) ;





}







class SkipIterator<E> implements Iterator<E> {
  final Iterator<E> _iterator;
  int _skipCount;

  SkipIterator(this._iterator, this._skipCount) ;



  external bool moveNext() ;





  external E get current ;
}

class SkipWhileIterable<E> extends Iterable<E> {
  final Iterable<E> _iterable;
  final _ElementPredicate<E> _f;

  SkipWhileIterable(this._iterable, this._f);

  external Iterator<E> get iterator ;


}

class SkipWhileIterator<E> implements Iterator<E> {
  final Iterator<E> _iterator;
  final _ElementPredicate<E> _f;


  SkipWhileIterator(this._iterator, this._f);

  external bool moveNext() ;









  external E get current ;
}

/**
 * The always empty [Iterable].
 */
class EmptyIterable<E> extends EfficientLengthIterable<E>
    implements HideEfficientLengthIterable<E> {
  const EmptyIterable();

  external Iterator<E> get iterator ;

  external void forEach(void action(E element)) ;

  external bool get isEmpty ;

  external int get length ;

  external E get first ;



  external E get last ;



  external E get single ;



  external E elementAt(int index) ;



  external bool contains(Object? element) ;

  external bool every(bool test(E element)) ;

  external bool any(bool test(E element)) ;

  external E firstWhere(bool test(E element), {E Function()? orElse}) ;




  external E lastWhere(bool test(E element), {E Function()? orElse}) ;




  external E singleWhere(bool test(E element), {E Function()? orElse}) ;




  external String join([String separator = ""]) ;

  external Iterable<E> where(bool test(E element)) ;

  external Iterable<T> map<T>(T toElement(E element)) ;

  external E reduce(E combine(E value, E element)) ;



  external T fold<T>(T initialValue, T combine(T previousValue, E element)) ;



  external Iterable<E> skip(int count) ;




  external Iterable<E> skipWhile(bool test(E element)) ;

  external Iterable<E> take(int count) ;




  external Iterable<E> takeWhile(bool test(E element)) ;

  external List<E> toList({bool growable = true}) ;

  external Set<E> toSet() ;
}

/** The always empty iterator. */
class EmptyIterator<E> implements Iterator<E> {
  const EmptyIterator();
  external bool moveNext() ;
  external E get current ;


}

class FollowedByIterable<E> extends Iterable<E> {
  final Iterable<E> _first;
  final Iterable<E> _second;
  FollowedByIterable(this._first, this._second);

  factory FollowedByIterable.firstEfficient(
    EfficientLengthIterable<E> first,
    Iterable<E> second,
  ) ;






  external Iterator<E> get iterator ;

  external int get length ;
  external bool get isEmpty ;
  external bool get isNotEmpty ;

  // May be more efficient if either iterable is a Set.
  external bool contains(Object? value) ;


  external E get first ;





  external E get last ;









  // If linear sequences of `followedBy` becomes an issue, we can flatten
  // into a list of iterables instead of a tree or spine.
}

class EfficientLengthFollowedByIterable<E> extends FollowedByIterable<E>
    implements EfficientLengthIterable<E>, HideEfficientLengthIterable<E> {
  EfficientLengthFollowedByIterable(
    EfficientLengthIterable<E> first,
    EfficientLengthIterable<E> second,
  ) ;

  external E elementAt(int index) ;





  external E get first ;




  external E get last ;



}

class FollowedByIterator<E> implements Iterator<E> {

  Iterable<E>? _nextIterable;

  FollowedByIterator(Iterable<E> first, this._nextIterable)
    ;

  external bool moveNext() ;









  external E get current ;
}

class WhereTypeIterable<T> extends Iterable<T> {
  final Iterable<Object?> _source;
  WhereTypeIterable(this._source);
  external Iterator<T> get iterator ;
}

class WhereTypeIterator<T> implements Iterator<T> {
  final Iterator<Object?> _source;
  WhereTypeIterator(this._source);
  external bool moveNext() ;






  external T get current ;
}

/// Implementation of [NullableIterableExtensions.nonNulls].
///
/// A filtering iterable, so it doesn't have efficient length
/// and cannot forward most methods to the underlying [_source].
class NonNullsIterable<T extends Object> extends Iterable<T> {
  final Iterable<T?> _source;
  NonNullsIterable(this._source);








  external bool get isEmpty ;
  external bool get isNotEmpty ;
  external T get first ;

  external Iterator<T> get iterator ;
}

class NonNullsIterator<T extends Object> implements Iterator<T> {
  final Iterator<T?> _source;


  NonNullsIterator(this._source);

  external bool moveNext() ;











  external T get current ;
}

/// Implementation of [IterableExtensions.indexed].
///
/// Maps elements of [_source] one-to-one to record values,
/// so has the same length as the original, and can define many
/// operations in terms of the underlying source.
class IndexedIterable<T> extends Iterable<(int, T)> {
  final Iterable<T> _source;

  /// Offset applied to indices.
  ///
  /// Used to implement `skip` efficiently for iterables which can skip
  /// efficiently.
  final int _start;

  @pragma('vm:prefer-inline')
  factory IndexedIterable(Iterable<T> source, int start) ;






  IndexedIterable.nonEfficientLength(Iterable<T> source, int start)
    ;

  IndexedIterable._(this._source, this._start);

  external int get length ;
  external bool get isEmpty ;
  external bool get isNotEmpty ;

  external (int, T) get first ;
  external (int, T) get single ;
  external (int, T) elementAt(int index) ;

  external bool contains(Object? element) ;










  external Iterable<(int, T)> take(int count) ;




  external Iterable<(int, T)> skip(int count) ;




  @pragma('vm:prefer-inline')
  external Iterator<(int, T)> get iterator ;

}

class EfficientLengthIndexedIterable<T> extends IndexedIterable<T>
    implements
        EfficientLengthIterable<(int, T)>,
        HideEfficientLengthIterable<(int, T)> {
  EfficientLengthIndexedIterable(super._source, super._start) ;

  external (int, T) get last ;









  external bool contains(Object? element) ;








  external Iterable<(int, T)> take(int count) ;




  external Iterable<(int, T)> skip(int count) ;



}

class IndexedIterator<T> implements Iterator<(int, T)> {
  final Iterator<T> _source;
  final int _start;


  IndexedIterator(this._source, this._start);

  external bool moveNext() ;








  external (int, T) get current ;


}

/**
 * Creates errors throw by [Iterable] when the element count is wrong.
 */
abstract class IterableElementError {
  /** Error thrown by, e.g., [Iterable.first] when there is no result. */
  external static StateError noElement() ;
  /** Error thrown by, e.g., [Iterable.single] if there are too many results. */
  external static StateError tooMany() ;
  /** Error thrown by, e.g., [List.setRange] if there are too few elements. */
  external static StateError tooFew() ;
}
