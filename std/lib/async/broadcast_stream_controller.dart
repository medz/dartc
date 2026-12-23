// Copyright (c) 2012, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:async";

class _BroadcastStream<T> extends _ControllerStream<T> {
  _BroadcastStream(_StreamControllerLifecycle<T> controller)
    ;

  external bool get isBroadcast ;
}

class _BroadcastSubscription<T> extends _ControllerSubscription<T> {



  // TODO(lrn): Use the _state field on _ControllerSubscription to
  // also store this state. Requires that the subscription implementation
  // does not assume that it's use of the state integer is the only use.
   // Initialized to help dart2js type inference.




  _BroadcastSubscription(
    _StreamControllerLifecycle<T> controller,
    void onData(T data)?,
    Function? onError,
    void onDone()?,
    bool cancelOnError,
  )  ;



















  // The controller._recordPause doesn't do anything for a broadcast controller,
  // so we don't bother calling it.


  // The controller._recordResume doesn't do anything for a broadcast
  // controller, so we don't bother calling it.


  // _onCancel is inherited.
}

abstract class _BroadcastStreamController<T>
    implements _StreamControllerBase<T> {






  void Function()? onListen;
  FutureOr<void> Function()? onCancel;

  // State of the controller.


  // Double-linked list of active listeners.



  // Extra state used during an [addStream] call.















  _BroadcastStreamController(this.onListen, this.onCancel)
    ;

  external void Function() get onPause ;





  external void set onPause(void onPauseHandler()?) ;





  external void Function() get onResume ;





  external void set onResume(void onResumeHandler()?) ;





  // StreamController interface.

  external Stream<T> get stream ;

  external StreamSink<T> get sink ;

  external bool get isClosed ;

  /// A broadcast controller is never paused.
  ///
  /// Each receiving stream may be paused individually, and they handle their
  /// own buffering.
  external bool get isPaused ;

  /// Whether there are currently one or more subscribers.
  external bool get hasListener ;


















  // Linked list helpers








































  // _StreamControllerLifecycle interface.













































  // EventSink interface.









  external void add(T data) ;




  external void addError(Object error, [StackTrace? stackTrace]) ;





  external Future<void> close() ;











  external Future<void> get done ;

  external Future addStream(Stream<T> stream, {bool? cancelOnError}) ;







  // _EventSink interface, called from AddStreamState.
















  // Event handling.





















































}

class _SyncBroadcastStreamController<T> extends _BroadcastStreamController<T>
    implements SynchronousStreamController<T> {
  _SyncBroadcastStreamController(void onListen()?, void onCancel()?)
    ;

  // EventDispatch interface.















































}

class _AsyncBroadcastStreamController<T> extends _BroadcastStreamController<T> {
  _AsyncBroadcastStreamController(void onListen()?, void onCancel()?)
    ;

  // EventDispatch interface.



































}

/// Stream controller that is used by [Stream.asBroadcastStream].
///
/// This stream controller allows incoming events while it is firing
/// other events. This is handled by delaying the events until the
/// current event is done firing, and then fire the pending events.
///
/// This class extends [_SyncBroadcastStreamController]. Events of
/// an "asBroadcastStream" stream are always initiated by events
/// on another stream, and it is fine to forward them synchronously.
class _AsBroadcastStreamController<T> extends _SyncBroadcastStreamController<T>
    implements _EventDispatch<T> {


  _AsBroadcastStreamController(void onListen()?, void onCancel()?)
    ;










  external void add(T data) ;








  external void addError(Object error, [StackTrace? stackTrace]) ;



















  external Future<void> close() ;


















}
