// Copyright (c) 2012, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:async";



































































abstract class _Completer<T> implements Completer<T> {
  @pragma("vm:entry-point")
  final _Future<T> future ;

  // Overridden by either a synchronous or asynchronous implementation.
  void complete([FutureOr<T>? value]);

  external void completeError(Object error, [StackTrace? stackTrace]) ;




  // Overridden by either a synchronous or asynchronous implementation.


  // The future's _isComplete doesn't take into account pending completions.
  // We therefore use _mayComplete.
  external bool get isCompleted ;
}

/// Completer which completes future asynchronously.
@pragma("vm:entry-point")
class _AsyncCompleter<T> extends _Completer<T> {
  external void complete([FutureOr<T>? value]) ;







}

/// Completer which completes future synchronously.
///
/// Created by [Completer.sync]. Use with caution.
@pragma("vm:entry-point")
class _SyncCompleter<T> extends _Completer<T> {
  external void complete([FutureOr<T>? value]) ;







}

class _FutureListener<S, T> {
  // Keep in sync with sdk/runtime/vm/stack_trace.cc.
  static const int maskValue = 1 << 0;
  static const int maskError = 1 << 1;
  static const int maskTestError = 1 << 2;
  static const int maskWhenComplete = 1 << 3;
  static const int maskAwait = 1 << 4;
  static const int stateChain = 0;
  // Handles values, passes errors on.
  static const int stateThen = maskValue;
  // Handles values and errors.
  static const int stateThenOnerror = maskValue | maskError;
  // Handles values and error. Created by the implementation of `await`.
  static const int stateThenAwait = stateThenOnerror | maskAwait;
  // Handles errors, has errorCallback.
  static const int stateCatchError = maskError;
  // Ignores both values and errors. Has no callback or errorCallback.
  // The [result] future is ignored, its always the same as the source.
  static const int stateCatchErrorTest = maskError | maskTestError;
  static const int stateWhenComplete = maskWhenComplete;
  static const int maskType =
      maskValue | maskError | maskTestError | maskWhenComplete;

  // Listeners on the same future are linked through this link.



  // The future to complete when this listener is activated.
  @pragma("vm:entry-point")
  final _Future<T> result;

  // Which fields means what.
  @pragma("vm:entry-point")
  final int state;

  // Used for then/whenDone callback and error test
  @pragma("vm:entry-point")
  final Function? callback;

  // Used for error callbacks.
  final Function? errorCallback;

  _FutureListener.then(
    this.result,
    FutureOr<T> Function(S) onValue,
    Function? errorCallback,
  )

;

  _FutureListener.thenAwait(
    this.result,
    FutureOr<T> Function(S) onValue,
    Function errorCallback,
  )

;

  _FutureListener.catchError(this.result, this.errorCallback, this.callback)
    ;

  _FutureListener.whenComplete(this.result, this.callback)

;



  external bool get handlesValue ;
  external bool get handlesError ;
  external bool get hasErrorTest ;
  external bool get handlesComplete ;


















  /// Whether this listener has an error callback.
  ///
  /// This function must only be called if the listener [handlesError].
  external bool get hasErrorCallback ;




  @pragma("vm:recognized", "other")
  @pragma("vm:never-inline")
  @pragma("vm:invisible")
  external FutureOr<T> handleValue(S sourceResult) ;



  external bool matchesErrorTest(AsyncError asyncError) ;








  external FutureOr<T> handleError(AsyncError asyncError) ;









































  external dynamic handleWhenComplete() ;




  // Whether the [value] future should be awaited and the [future] completed
  // with its result, rather than just completing the [future] directly
  // with the [value].
  external bool shouldChain(Future<dynamic> value) ;
}

class _Future<T> implements Future<T> {














































  /// Zone that the future was completed from.
  /// This is the zone that an error result belongs to.
  ///
  /// Until the future is completed, the field may hold the zone that
  /// listener callbacks used to create this future should be run in.
  final Zone _zone;

















  // This constructor is used by async/await.
  _Future() ;

  // Empty `_Future` in a given zone.
  _Future.zone(this._zone);

  // Constructor used by [Future.value].
  _Future.immediate(FutureOr<T> result)  ;



  /// Creates a future with the value and the specified zone.
  _Future.zoneValue(T value, this._zone) ;



  _Future.immediateError(AsyncError error)  ;



  /// Creates a future that is already completed with the value.
  _Future.value(T value) ;
















  external Future<R> then<R>(FutureOr<R> f(T value), {Function? onError}) ;



















































  external Future<T> catchError(Function onError, {bool test(Object error)?}) ;












  // Used by extension method `onError` to up-cast the result to `R`.
  //
  // Not public because we cannot statically ensure that [R] is a supertype
  // of [T].
  //
  // Avoids needing to allocate an extra value handler to do the up cast,
  // which is needed if using `.then`.











  external Future<T> whenComplete(dynamic action()) ;









  external Stream<T> asStream() ;





















  // This method is used by async/await.






















































































































































































































































  // Completes future in a later microtask.






























































































































































































































































































  @pragma("vm:entry-point")
  external Future<T> timeout(Duration timeLimit, {FutureOr<T> onTimeout()?}) ;











































}





























// Names for positional arguments to _chainCoreFuture.


