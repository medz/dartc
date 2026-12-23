part of 'async.dart';

/// Sends each event to all who listen when it comes.
base class _BroadcastController<T>(
  @override var void Function()? onListen,
  @override var FutureOr<void> Function()? onCancel,
) extends _ControllerBase<T> {
  /// Who listens. A change makes a new list, so that an event on its way
  /// reaches those who listened when it came.
  var _subscriptions = <_HubSubscription<T>>[];

  /// Whether [onListen] ran and [onCancel] did not since.
  var _isListenedTo = false;

  var _isSending = false;

  @override
  bool get isBroadcast => true;

  @override
  void Function()? get onPause => _noPauses();

  @override
  set onPause(void Function()? callback) => _noPauses();

  @override
  void Function()? get onResume => _noPauses();

  @override
  set onResume(void Function()? callback) => _noPauses();

  Never _noPauses() =>
      throw UnsupportedError('A broadcast stream controller is never paused');

  @override
  bool get hasListener => _subscriptions.isNotEmpty;

  @override
  bool get isPaused => false;

  @override
  bool get _isAbandoned => false;

  @override
  void _send(_Event<T> event) {
    _isSending = true;
    for (final subscription in _subscriptions) {
      _dispatch(subscription, _Event(event.kind, event.value, event.error));
    }
    _isSending = false;
    if (_subscriptions.isEmpty) _leave();
  }

  void _dispatch(_HubSubscription<T> subscription, _Event<T> event) =>
      subscription._put(event);

  @override
  StreamSubscription<T> _listen(
    void Function(T event)? onData,
    Function? onError,
    void Function()? onDone,
    bool cancelsOnError,
  ) {
    final subscription = _HubSubscription(
      this,
      onData,
      onError,
      onDone,
      cancelsOnError,
    );
    if (isClosed) return subscription.._put(_Event(.done, null, null));
    _subscriptions = [..._subscriptions, subscription];
    if (!_isListenedTo) {
      _isListenedTo = true;
      if (onListen case final callback?) subscription._call(callback);
    }
    return subscription;
  }

  @override
  Future<void>? _cancel(_HubSubscription<T> subscription) {
    if (_subscriptions.isEmpty) return null;
    _subscriptions = [
      for (final other in _subscriptions)
        if (!identical(other, subscription)) other,
    ];
    return _subscriptions.isEmpty && !_isSending ? _leave() : null;
  }

  /// Tells that nobody listens any more, once an event has reached everyone.
  Future<void>? _leave() {
    final wasListenedTo = _isListenedTo;
    // The callback itself can close this or listen again.
    _isListenedTo = false;
    final canceled = wasListenedTo ? _runOnCancel() : null;
    if (isClosed) _finishDone();
    return canceled;
  }
}

final class _SyncBroadcastController<T>(super.onListen, super.onCancel)
    extends _BroadcastController<T>
    implements SynchronousStreamController<T> {
  @override
  void _checkOpen() {
    if (_isSending) {
      throw StateError('Cannot send an event while sending another');
    }
    super._checkOpen();
  }

  @override
  Future<void> close() {
    if (!isClosed) _checkOpen();
    return super.close();
  }

  @override
  void _dispatch(_HubSubscription<T> subscription, _Event<T> event) =>
      subscription._give(event);

  /// Sends the events of [source].
  StreamSubscription<T> _forward(Stream<T> source) => source.listen(
    (value) => _send(_Event(.data, value, null)),
    onError: (Object error, StackTrace stackTrace) =>
        _send(_Event(.error, null, AsyncError(error, stackTrace))),
    onDone: close,
  );
}

/// The stream [derived] from [source], which works on an event of a broadcast
/// stream once for all who listen.
Stream<T> _derivedOnce<T>(Stream<Object?> source, Stream<T> derived) {
  if (!source.isBroadcast) return derived;
  late StreamSubscription<T> subscription;
  late final _SyncBroadcastController<T> controller;
  controller = _SyncBroadcastController(
    () => subscription = controller._forward(derived),
    () => subscription.cancel(),
  );
  return controller.stream;
}

/// Shares one subscription to a stream between any number of listeners.
final class _SharedStream<T>(
  final Stream<T> _source,
  final void Function(StreamSubscription<T> subscription)? _onListen,
  final void Function(StreamSubscription<T> subscription)? _onCancel,
) extends Stream<T> {
  final Zone _zone = Zone._current;
  late final _controller = _SyncBroadcastController<T>(
    _start,
    _stop as FutureOr<void> Function(),
  );
  _SharedSubscription<T>? _subscription;

  @override
  bool get isBroadcast => true;

  @override
  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _controller._listen(onData, onError, onDone, cancelOnError ?? false);

  void _start() {
    final subscription = _subscription ??= _SharedSubscription(
      _controller._forward(_source),
    );
    final callback = _onListen;
    if (callback != null) _zone.runUnary(callback, subscription);
  }

  void _stop() {
    final callback = _onCancel;
    if (callback != null) _zone.runUnary(callback, _subscription!);
  }
}

/// The subscription of a shared stream, whose events belong to its listeners.
final class _SharedSubscription<T>(final StreamSubscription<T> _source)
    implements StreamSubscription<T> {
  @override
  Future<void> cancel() => _source.cancel();

  @override
  void pause([Future<void>? resumeSignal]) => _source.pause(resumeSignal);

  @override
  void resume() => _source.resume();

  @override
  bool get isPaused => _source.isPaused;

  @override
  void onData(void Function(T data)? handleData) => _refuse();

  @override
  void onError(Function? handleError) => _refuse();

  @override
  void onDone(void Function()? handleDone) => _refuse();

  @override
  Future<E> asFuture<E>([E? futureValue]) => _refuse();

  Never _refuse() => throw UnsupportedError(
    'Cannot change the handlers of the source of a broadcast stream',
  );
}
