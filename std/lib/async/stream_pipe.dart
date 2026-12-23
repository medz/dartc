// Copyright (c) 2012, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:async";



























































// Helper function to cancel a subscription and wait for the potential future,
// before completing with a value.









/// A [Stream] that forwards subscriptions to another stream.
///
/// This stream implements [Stream], but forwards all subscriptions
/// to an underlying stream, and wraps the returned subscription to
/// modify the events on the way.
///
/// This class is intended for internal use only.
abstract class _ForwardingStream<S, T> extends Stream<T> {
  final Stream<S> _source;

  _ForwardingStream(this._source);

  external bool get isBroadcast ;

  external StreamSubscription<T> listen(
    void onData(T value)?, {
    Function? onError,
    void onDone()?,
    bool? cancelOnError,
  }) ;


















  // Override the following methods in subclasses to change the behavior.










}

/// Abstract superclass for subscriptions that forward to other subscriptions.
class _ForwardingStreamSubscription<S, T>
    extends _BufferingStreamSubscription<T> {
  final _ForwardingStream<S, T> _stream;



  _ForwardingStreamSubscription(
    this._stream,
    void onData(T data)?,
    Function? onError,
    void onDone()?,
    bool cancelOnError,
  )  ;







  // _StreamSink interface.
  // Transformers sending more than one event have no way to know if the stream
  // is canceled or closed after the first, so we just ignore remaining events.











  // StreamSubscription callbacks.


















  // Methods used as listener on source subscription.












}

// -------------------------------------------------------------------
// Stream transformers used by the default Stream implementation.
// -------------------------------------------------------------------














class _WhereStream<T> extends _ForwardingStream<T, T> {


  _WhereStream(Stream<T> source, bool test(T value))

;













}

typedef _Transformation<S, T> = T Function(S value);

/// A stream pipe that converts data events before passing them on.
class _MapStream<S, T> extends _ForwardingStream<S, T> {


  _MapStream(Stream<S> source, T transform(S event))

;











}

/// A stream pipe that converts data events before passing them on.
class _ExpandStream<S, T> extends _ForwardingStream<S, T> {


  _ExpandStream(Stream<S> source, Iterable<T> expand(S event))

;












}

/// A stream pipe that converts or disposes error events
/// before passing them on.
class _HandleErrorStream<T> extends _ForwardingStream<T, T> {
  final void Function(Object, StackTrace) _onError;
  final bool Function(Object)? _test;

  _HandleErrorStream(Stream<T> source, this._onError, this._test)
    ;































}

class _TakeStream<T> extends _ForwardingStream<T, T> {


  _TakeStream(Stream<T> source, int count) ;



































}

/// A [_ForwardingStreamSubscription] with one extra state field.
///
/// Use by several different classes, storing an integer, bool or general.
class _StateStreamSubscription<S, T>
    extends _ForwardingStreamSubscription<T, T> {
  S _subState;

  _StateStreamSubscription(
    _ForwardingStream<T, T> stream,
    void onData(T data)?,
    Function? onError,
    void onDone()?,
    bool cancelOnError,
    this._subState,
  ) ;
}

class _TakeWhileStream<T> extends _ForwardingStream<T, T> {


  _TakeWhileStream(Stream<T> source, bool test(T value))

;

















}

class _SkipStream<T> extends _ForwardingStream<T, T> {


  _SkipStream(Stream<T> source, int count)

 ;






























}

class _SkipWhileStream<T> extends _ForwardingStream<T, T> {


  _SkipWhileStream(Stream<T> source, bool test(T value))

;






































}

class _DistinctStream<T> extends _ForwardingStream<T, T> {




  _DistinctStream(Stream<T> source, bool equals(T a, T b)?)

;












































}
