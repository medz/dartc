part of 'async.dart';

/// Called when a stream is listened to, paused or resumed.
typedef ControllerCallback = void Function();

/// Called when a stream is canceled, which waits for what this returns.
typedef ControllerCancelCallback = FutureOr<void> Function();

/// Makes a stream and sends its events.
abstract interface class StreamController<T> implements StreamSink<T> {
  factory({
    ControllerCallback? onListen,
    ControllerCallback? onPause,
    ControllerCallback? onResume,
    ControllerCancelCallback? onCancel,
    bool sync = false,
  }) => sync
      ? _SyncController<T>(onListen, onPause, onResume, onCancel)
      : _Controller<T>(onListen, onPause, onResume, onCancel);

  factory broadcast({
    ControllerCallback? onListen,
    ControllerCallback? onCancel,
    bool sync = false,
  }) => sync
      ? _SyncBroadcastController<T>(
          onListen,
          onCancel as ControllerCancelCallback?,
        )
      : _BroadcastController<T>(
          onListen,
          onCancel as ControllerCancelCallback?,
        );

  Stream<T> get stream;
  abstract ControllerCallback? onListen;
  abstract ControllerCallback? onPause;
  abstract ControllerCallback? onResume;
  abstract ControllerCancelCallback? onCancel;
  StreamSink<T> get sink;
  bool get isClosed;
  bool get isPaused;
  bool get hasListener;

  @override
  void add(T event);

  @override
  void addError(Object error, [StackTrace? stackTrace]);

  @override
  Future close();

  @override
  Future get done;

  @override
  Future addStream(Stream<T> source, {bool? cancelOnError});
}

/// A controller whose events reach the listeners before the call returns.
abstract interface class SynchronousStreamController<T>()
    implements StreamController<T> {
  @override
  void add(T data);

  @override
  void addError(Object error, [StackTrace? stackTrace]);

  @override
  Future close();
}

/// A controller that gives its listeners' events to subscriptions.
abstract mixin class _Hub<T>() {
  bool get isBroadcast;

  StreamSubscription<T> _listen(
    void Function(T event)? onData,
    Function? onError,
    ControllerCallback? onDone,
    bool cancelsOnError,
  );

  void _pause() {}
  void _resume() {}
  Future<void>? _cancel(_HubSubscription<T> subscription);
}

final class _HubSubscription<T>(
  final _Hub<T> _hub,
  super.onData,
  super.onError,
  super.onDone,
  super._cancelsOnError,
) extends _Subscription<T> {
  @override
  bool get _hasSource => true;

  @override
  void _pauseSource() => _hub._pause();

  @override
  void _resumeSource() => _hub._resume();

  @override
  Future<void>? _cancelSource() => _hub._cancel(this);
}

final class _HubStream<T>(final _Hub<T> _hub) extends Stream<T> {
  @override
  bool get isBroadcast => _hub.isBroadcast;

  @override
  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    ControllerCallback? onDone,
    bool? cancelOnError,
  }) => _hub._listen(onData, onError, onDone, cancelOnError ?? false);

  /// A controller gives equal streams each time it is asked.
  @override
  bool operator ==(Object other) =>
      other is _HubStream<Object?> && identical(_hub, other._hub);

  @override
  int get hashCode => identityHashCode(_hub);
}

final class _HubSink<T>(final StreamController<T> _controller)
    implements StreamSink<T> {
  @override
  void add(T event) => _controller.add(event);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _controller.addError(error, stackTrace);

  @override
  Future close() => _controller.close();

  @override
  Future addStream(Stream<T> stream) => _controller.addStream(stream);

  @override
  Future get done => _controller.done;
}

/// What all controllers do before an event goes to a listener.
abstract base class _ControllerBase<T>()
    with _Hub<T>
    implements StreamController<T> {
  /// What [done] gives, once somebody has asked. So it is of a zone that waits
  /// for it, as the one that made this may run nothing meanwhile.
  _Future<void>? _done;

  /// The stream that [addStream] adds.
  _AddedStream<T>? _added;

  @override
  var isClosed = false;

  @override
  Stream<T> get stream => _HubStream(this);

  @override
  StreamSink<T> get sink => _HubSink(this);

  /// A cancellation ends the events, whatever [onCancel] still does. It can wait
  /// for this itself.
  @override
  Future<void> get done => _done ??= _isAbandoned ? _nothing : _Future<void>();

  /// Whether nobody will ever get an event of this controller.
  bool get _isAbandoned;

  void _send(_Event<T> event);

  void _checkOpen() {
    if (isClosed) throw StateError('Cannot add an event after closing');
    if (_added != null) {
      throw StateError('Cannot add an event while adding a stream');
    }
  }

  @override
  void add(T event) {
    _checkOpen();
    _send(_Event(.data, event, null));
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {
    _checkOpen();
    _send(_Event(.error, null, _intercept(Zone._current, error, stackTrace)));
  }

  @override
  Future<void> close() {
    if (isClosed) return done;
    if (_added != null) _checkOpen();
    isClosed = true;
    // The event can end this at once, and then nobody waits for listeners.
    if (isBroadcast) _done ??= _Future<void>();
    _send(_Event(.done, null, null));
    return done;
  }

  @override
  Future addStream(Stream<T> source, {bool? cancelOnError}) {
    _checkOpen();
    if (_isAbandoned) return _Future<void>.valued(null);
    final added = _added = _AddedStream(this);
    added._start(source, cancelOnError ?? false);
    return added._finished;
  }

  void _finishDone() {
    final done = _done;
    if (done != null && !done._isSettled) done._settle(null, later: true);
  }
}

/// A stream whose events a controller sends as its own.
final class _AddedStream<T>(final _ControllerBase<T> _controller) {
  final _finished = _Future<void>();
  late final StreamSubscription<T> _subscription;

  void _start(Stream<T> source, bool cancelsOnError) {
    _subscription = source.listen(
      (value) => _controller._send(_Event(.data, value, null)),
      onError: (Object error, StackTrace stackTrace) {
        _controller._send(_Event(.error, null, AsyncError(error, stackTrace)));
        if (cancelsOnError) _finish();
      },
      onDone: _finish,
      cancelOnError: cancelsOnError,
    );
    if (_controller.isPaused) _subscription.pause();
  }

  void _finish() {
    _controller._added = null;
    _finished._settle(null, later: true);
  }

  /// An error of this belongs to who cancels.
  Future<void> _cancel() {
    _controller._added = null;
    return _subscription.cancel().whenComplete(_finish);
  }
}

base class _Controller<T>(
  @override var ControllerCallback? onListen,
  @override var ControllerCallback? onPause,
  @override var ControllerCallback? onResume,
  @override var ControllerCancelCallback? onCancel,
) extends _ControllerBase<T> {
  /// The events before there is a listener.
  final _early = _Events<T>();
  _HubSubscription<T>? _subscription;
  var _wasListened = false;

  @override
  bool get isBroadcast => false;

  @override
  bool get hasListener => _subscription != null;

  /// A listener that was resumed first gets the events that wait. More of them
  /// still have to wait until [onResume].
  @override
  bool get isPaused => switch (_subscription) {
    null => !_wasListened,
    final own => own.isPaused || own._isSourcePaused,
  };

  @override
  bool get _isAbandoned => _wasListened && _subscription == null;

  @override
  void _send(_Event<T> event) {
    final subscription = _subscription;
    if (subscription != null) {
      _dispatch(subscription, event);
    } else if (!_wasListened) {
      _early._keepEvent(event);
    }
  }

  void _dispatch(_HubSubscription<T> subscription, _Event<T> event) =>
      subscription._put(event);

  @override
  StreamSubscription<T> _listen(
    void Function(T event)? onData,
    Function? onError,
    ControllerCallback? onDone,
    bool cancelsOnError,
  ) {
    if (_wasListened) throw StateError('Stream has already been listened to');
    _wasListened = true;
    final subscription = _subscription = _HubSubscription(
      this,
      onData,
      onError,
      onDone,
      cancelsOnError,
    ).._takeOver(_early);
    if (subscription._hasEvent) subscription._schedule();
    _added?._subscription.resume();
    final callback = onListen;
    if (callback != null) subscription._call(callback);
    return subscription;
  }

  @override
  void _pause() {
    _added?._subscription.pause();
    _callBack(onPause);
  }

  @override
  void _resume() {
    _added?._subscription.resume();
    _callBack(onResume);
  }

  @override
  Future<void>? _cancel(_HubSubscription<T> subscription) {
    _subscription = null;
    final added = _added?._cancel(), callback = onCancel;
    final canceled = callback == null
        ? added
        : added == null
        ? _canceledBy(callback)
        : added.whenComplete(callback);
    if (canceled != null) return canceled.whenComplete(_finishDone);
    _finishDone();
    return null;
  }

  /// Runs [callback], and gives the future to wait for if there is one.
  Future<void>? _canceledBy(FutureOr<void> Function() callback) {
    try {
      final Object? result = callback() as Object?;
      return result is Future<void> ? result : null;
    } catch (error, stackTrace) {
      return _Future<void>()
        .._failLater(_intercept(Zone._current, error, stackTrace));
    }
  }
}

/// Runs a callback about the state of a stream. Its errors are nobody else's.
void _callBack(ControllerCallback? callback) {
  if (callback != null) Zone._current.runGuarded(callback);
}

final class _SyncController<T>(
  super.onListen,
  super.onPause,
  super.onResume,
  super.onCancel,
) extends _Controller<T> implements SynchronousStreamController<T> {
  @override
  void _dispatch(_HubSubscription<T> subscription, _Event<T> event) =>
      subscription._give(event);
}

/// A stream whose every listener has a controller of its own.
abstract interface class MultiStreamController<T>()
    implements StreamController<T> {
  void addSync(T value);
  void addErrorSync(Object error, [StackTrace? stackTrace]);
  void closeSync();
}

final class _MultiController<T>()
    extends _Controller<T>
    implements MultiStreamController<T> {
  this : super(null, null, null, null);

  @override
  Stream<T> get stream =>
      throw UnsupportedError('The stream of a multi-stream controller');

  @override
  void addSync(T value) {
    _checkOpen();
    _subscription?._add(value);
  }

  @override
  void addErrorSync(Object error, [StackTrace? stackTrace]) {
    _checkOpen();
    _subscription?._addError(_intercept(Zone._current, error, stackTrace));
  }

  @override
  void closeSync() {
    if (isClosed) return;
    _checkOpen();
    isClosed = true;
    _subscription?._close();
  }
}

final class _MultiStream<T>(
  final void Function(MultiStreamController<T>) _onListen,
  @override final bool isBroadcast,
) extends Stream<T> {
  @override
  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    ControllerCallback? onDone,
    bool? cancelOnError,
  }) {
    final controller = _MultiController<T>();
    controller.onListen = () => _onListen(controller);
    return controller._listen(onData, onError, onDone, cancelOnError ?? false);
  }
}
