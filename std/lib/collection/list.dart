// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:collection";

/// Abstract implementation of a list.
///
/// `ListBase` can be used as a base class for implementing the `List`
/// interface.
///
/// This class implements all read operations using only the `length` and
/// `operator[]` and members. It implements write operations using those and
/// `add`, `length=` and `operator[]=`
/// Classes using this base class should implement those five operations.
///
/// **NOTICE**: For backwards compatibility reasons,
/// there is a default implementation of `add`
/// which only works for lists with a nullable element type.
/// For list with a non-nullable element type,
/// the `add` method must be implemented.
///
/// **NOTICE**: Forwarding just the four `length` and `[]` read/write operations
/// to a normal growable [List] (as created by a `[]` literal)
/// will give very bad performance for `add` and `addAll` operations
/// of `ListBase`.
/// These operations are implemented by
/// increasing the length of the list by one for each `add` operation,
/// and repeatedly increasing the length of a growable list is not efficient.
/// To avoid this, override 'add' and 'addAll' to also forward directly
/// to the growable list, or, if possible, use `DelegatingList` from
/// "package:collection/collection.dart" instead of a `ListMixin`.
// TODO: @Deprecated("Use List instead")
abstract mixin class ListBase<E> implements List<E> {
  const ListBase();

  // Iterable interface.
  // TODO(lrn): When we get composable mixins, reuse IterableMixin instead
  // of redeclaring everything.
  @pragma('vm:prefer-inline')
  external Iterator<E> get iterator ;

  external E elementAt(int index) ;

  external Iterable<E> followedBy(Iterable<E> other) ;


  external void forEach(void action(E element)) ;









  @pragma("vm:prefer-inline")
  external bool get isEmpty ;

  external bool get isNotEmpty ;

  external E get first ;




  external void set first(E value) ;




  external E get last ;




  external void set last(E value) ;




  external E get single ;





  external bool contains(Object? element) ;










  external bool every(bool test(E element)) ;










  external bool any(bool test(E element)) ;










  external E firstWhere(bool test(E element), {E Function()? orElse}) ;












  external E lastWhere(bool test(E element), {E Function()? orElse}) ;












  external E singleWhere(bool test(E element), {E Function()? orElse}) ;





















  external String join([String separator = ""]) ;





  external Iterable<E> where(bool test(E element)) ;

  external Iterable<T> whereType<T>() ;

  external Iterable<T> map<T>(T f(E element)) ;

  external Iterable<T> expand<T>(Iterable<T> f(E element)) ;


  external E reduce(E combine(E previousValue, E element)) ;












  external T fold<T>(T initialValue, T combine(T previousValue, E element)) ;











  external Iterable<E> skip(int count) ;

  external Iterable<E> skipWhile(bool test(E element)) ;



  external Iterable<E> take(int count) ;


  external Iterable<E> takeWhile(bool test(E element)) ;



  external List<E> toList({bool growable = true}) ;









  external Set<E> toSet() ;







  // List interface.
  external void add(E element) ;




  external void addAll(Iterable<E> iterable) ;








  external bool remove(Object? element) ;























  external void removeWhere(bool test(E element)) ;



  external void retainWhere(bool test(E element)) ;





















  external void clear() ;



  external List<R> cast<R>() ;
  external E removeLast() ;








  external void sort([int Function(E a, E b)? compare]) ;







  external void shuffle([Random? random]) ;












  external Map<int, E> asMap() ;



  external List<E> operator +(List<E> other) ;

  external List<E> sublist(int start, [int? end]) ;







  external Iterable<E> getRange(int start, int end) ;




  external void removeRange(int start, int end) ;






  external void fillRange(int start, int end, [E? fill]) ;









  external void setRange(int start, int end, Iterable<E> iterable, [int skipCount = 0]) ;






























  external void replaceRange(int start, int end, Iterable<E> newContents) ;








































  external int indexOf(Object? element, [int start = 0]) ;







  external int indexWhere(bool test(E element), [int start = 0]) ;







  external int lastIndexOf(Object? element, [int? start]) ;








  external int lastIndexWhere(bool test(E element), [int? start]) ;








  external void insert(int index, E element) ;










  external E removeAt(int index) ;





  external void insertAll(int index, Iterable<E> iterable) ;
































  external void setAll(int index, Iterable<E> iterable) ;









  external Iterable<E> get reversed ;

  external String toString() ;

  /// Converts a [List] to a [String].
  ///
  /// Converts [list] to a string by converting each element to a string (by
  /// calling [Object.toString]), joining them with ", ", and wrapping the
  /// result in `[` and `]`.
  ///
  /// Handles circular references where converting one of the elements
  /// to a string ends up converting [list] to a string again.
  external static String listToString(List<Object?> list) ;

}

/// Base mixin implementation of a [List] class.
///
/// `ListMixin` can be used as a mixin to make a class implement
/// the `List` interface.
///
/// This mixin implements all read operations using only the `length` and
/// `operator[]` and members. It implements write operations using those and
/// `add`, `length=` and `operator[]=`.
/// Classes using this mixin should implement those five operations.
///
/// **NOTICE**: For backwards compatibility reasons,
/// there is a default implementation of `add`
/// which only works for lists with a nullable element type.
/// For lists with a non-nullable element type,
/// the `add` method must be implemented.
///
/// **NOTICE**: Forwarding just the four `length` and `[]` read/write operations
/// to a normal growable [List] (as created by a `[]` literal)
/// will give very bad performance for `add` and `addAll` operations
/// of `ListMixin`.
/// These operations are implemented by
/// increasing the length of the list by one for each `add` operation,
/// and repeatedly increasing the length of a growable list is not efficient.
/// To avoid this, override 'add' and 'addAll' to also forward directly
/// to the growable list, or, if possible, use `DelegatingList` from
/// "package:collection/collection.dart" instead of a `ListMixin`.
// TODO: @Deprecated("Use List instead")
typedef ListMixin<E> = ListBase<E>;
