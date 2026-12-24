// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:_internal";

/**
 * Mixin that throws on the length changing operations of [List].
 *
 * Intended to mix-in on top of [ListMixin] for fixed-length lists.
 */
mixin FixedLengthListMixin<E> {
  /** This operation is not supported by a fixed length list. */
  external set length(int newLength) ;



  /** This operation is not supported by a fixed length list. */
  external void add(E value) ;



  /** This operation is not supported by a fixed length list. */
  external void insert(int index, E value) ;



  /** This operation is not supported by a fixed length list. */
  external void insertAll(int at, Iterable<E> iterable) ;



  /** This operation is not supported by a fixed length list. */
  external void addAll(Iterable<E> iterable) ;



  /** This operation is not supported by a fixed length list. */
  external bool remove(Object? element) ;



  /** This operation is not supported by a fixed length list. */
  external void removeWhere(bool test(E element)) ;



  /** This operation is not supported by a fixed length list. */
  external void retainWhere(bool test(E element)) ;



  /** This operation is not supported by a fixed length list. */
  external void clear() ;



  /** This operation is not supported by a fixed length list. */
  external E removeAt(int index) ;



  /** This operation is not supported by a fixed length list. */
  external E removeLast() ;



  /** This operation is not supported by a fixed length list. */
  external void removeRange(int start, int end) ;



  /** This operation is not supported by a fixed length list. */
  external void replaceRange(int start, int end, Iterable<E> iterable) ;


}

/**
 * Mixin for an unmodifiable [List] class.
 *
 * This overrides all mutating methods with methods that throw.
 * This mixin is intended to be mixed in on top of [ListMixin] on
 * unmodifiable lists.
 */
mixin UnmodifiableListMixin<E> implements List<E> {
  /** This operation is not supported by an unmodifiable list. */
  external void operator []=(int index, E value) ;



  /** This operation is not supported by an unmodifiable list. */
  external set length(int newLength) ;



  external set first(E element) ;



  external set last(E element) ;



  /** This operation is not supported by an unmodifiable list. */
  external void setAll(int at, Iterable<E> iterable) ;



  /** This operation is not supported by an unmodifiable list. */
  external void add(E value) ;



  /** This operation is not supported by an unmodifiable list. */
  external void insert(int index, E element) ;



  /** This operation is not supported by an unmodifiable list. */
  external void insertAll(int at, Iterable<E> iterable) ;



  /** This operation is not supported by an unmodifiable list. */
  external void addAll(Iterable<E> iterable) ;



  /** This operation is not supported by an unmodifiable list. */
  external bool remove(Object? element) ;



  /** This operation is not supported by an unmodifiable list. */
  external void removeWhere(bool test(E element)) ;



  /** This operation is not supported by an unmodifiable list. */
  external void retainWhere(bool test(E element)) ;



  /** This operation is not supported by an unmodifiable list. */
  external void sort([Comparator<E>? compare]) ;



  /** This operation is not supported by an unmodifiable list. */
  external void shuffle([Random? random]) ;



  /** This operation is not supported by an unmodifiable list. */
  external void clear() ;



  /** This operation is not supported by an unmodifiable list. */
  external E removeAt(int index) ;



  /** This operation is not supported by an unmodifiable list. */
  external E removeLast() ;



  /** This operation is not supported by an unmodifiable list. */
  external void setRange(int start, int end, Iterable<E> iterable, [int skipCount = 0]) ;



  /** This operation is not supported by an unmodifiable list. */
  external void removeRange(int start, int end) ;



  /** This operation is not supported by an unmodifiable list. */
  external void replaceRange(int start, int end, Iterable<E> iterable) ;



  /** This operation is not supported by an unmodifiable list. */
  external void fillRange(int start, int end, [E? fillValue]) ;


}

/**
 * Abstract implementation of a fixed-length list.
 *
 * All operations are defined in terms of `length`, `operator[]` and
 * `operator[]=`, which need to be implemented.
 */
abstract class FixedLengthListBase<E> = ListBase<E>
    with FixedLengthListMixin<E>;

/**
 * Abstract implementation of an unmodifiable list.
 *
 * All operations are defined in terms of `length` and `operator[]`,
 * which need to be implemented.
 */
abstract class UnmodifiableListBase<E> = ListBase<E>
    with UnmodifiableListMixin<E>;

final class _ListIndicesIterable extends ListIterable<int> {
  List _backedList;

  _ListIndicesIterable(this._backedList);

  external int get length ;
  external int elementAt(int index) ;



}

class ListMapView<E> extends UnmodifiableMapBase<int, E> {
  List<E> _values;

  ListMapView(this._values);

  external E? operator [](Object? key) ;
  external int get length ;

  external Iterable<E> get values ;
  external Iterable<int> get keys ;

  external bool get isEmpty ;
  external bool get isNotEmpty ;
  external bool containsValue(Object? value) ;
  external bool containsKey(Object? key) ;

  external void forEach(void f(int key, E value)) ;








}

final class ReversedListIterable<E> extends ListIterable<E> {
  Iterable<E> _source;
  ReversedListIterable(this._source);

  external int get length ;

  external E elementAt(int index) ;
}

/**
 * Creates errors thrown by unmodifiable lists when they are attempted modified.
 *
 * This class creates [UnsupportedError]s with specialized messages.
 */
abstract class UnmodifiableListError {
  /** Error thrown when trying to add elements to an unmodifiable list. */
  external static UnsupportedError add() ;


  /** Error thrown when trying to add elements to an unmodifiable list. */
  external static UnsupportedError change() ;


  /** Error thrown when trying to change the length of an unmodifiable list. */
  external static UnsupportedError length() ;


  /** Error thrown when trying to remove elements from an unmodifiable list. */
  external static UnsupportedError remove() ;

}

/**
 * Creates errors thrown by non-growable lists when they are attempted modified.
 *
 * This class creates [UnsupportedError]s with specialized messages.
 */
abstract class NonGrowableListError {
  /** Error thrown when trying to add elements to an non-growable list. */
  external static UnsupportedError add() ;


  /** Error thrown when trying to change the length of an non-growable list. */
  external static UnsupportedError length() ;


  /** Error thrown when trying to remove elements from an non-growable list. */
  external static UnsupportedError remove() ;

}

/**
 * Converts a growable list to a fixed length list with the same elements.
 *
 * For internal use only.
 * Only works on growable lists like the one created by `[]`.
 * May throw on any other list.
 *
 * The operation is efficient. It doesn't copy the elements, but converts
 * the existing list directly to a fixed length list.
 * That means that it is a destructive conversion.
 * The original list should not be used afterwards.
 *
 * The returned list may be the same list as the original,
 * or it may be a different list (according to [identical]).
 * The original list may have changed type to be a fixed list,
 * or become empty or been otherwise modified.
 * It will still be a valid object, so references to it will not, e.g., crash
 * the runtime if accessed, but no promises are made wrt. its contents.
 *
 * This unspecified behavior is the reason the function is not exposed to
 * users. We allow the underlying implementation to make the most efficient
 * conversion, at the cost of leaving the original list in an unspecified
 * state.
 */
external List<T> makeListFixedLength<T>(List<T> growableList);

/**
 * Converts a fixed-length list to an unmodifiable list.
 *
 * For internal use only.
 *
 * Only works for core fixed-length lists as created by
 * `List.filled(length)`/`List.empty()`,
 * or as returned by [makeListFixedLength].
 *
 * The operation is efficient. It doesn't copy the elements, but converts
 * the existing list directly to a fixed length list.
 * That means that it is a destructive conversion.
 * The original list reference should not be used afterwards.
 *
 * The unmodifiable list type is similar to the one used by const lists.
 */
external List<T> makeFixedListUnmodifiable<T>(List<T> fixedLengthList);
