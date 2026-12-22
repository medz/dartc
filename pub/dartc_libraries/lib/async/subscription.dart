part of 'async.dart';

/// A data, error or done event that waits for its subscription.
final class _Event<T>(
  final _EventKind kind,
  final T? value,
  final AsyncError? error,
) {
  _Event<T>? next;
}

enum _EventKind() {
  data,
  error,
  done,
}

/// Events in the order they came.
final class _Events<T>() {
  _Event<T>? _first;
  _Event<T>? _last;

  bool get isEmpty => _first == null;

  void add(_Event<T> event) {
    final last = _last;
    last == null ? _first = event : last.next = event;
    _last = event;
  }

  _Event<T> take() {
    final event = _first!;
    if ((_first = event.next) == null) _last = null;
    return event;
  }
}

/// Hands events to the callbacks of a listener, one at a time and never while
/// it is paused.
///
/// As a task it delivers one event that waits, so that each has a microtask
/// of its own.
base class _Subscription<T>(
  void Function(T event)? onData,
  Function? onError,
  void Function()? onDone,
  final bool _cancelsOnError,
) extends Task implements StreamSubscription<T> {
  this {
    this.onData(onData);
    this.onError(onError);
    this.onDone(onDone);
  }

  final Zone _zone = Zone._current;
  void Function(T event)? _onData;
  Function? _onError;
  void Function()? _onDone;
  var _waiting = _Events<T>();

  /// How many calls of [pause] have no [resume] yet.
  var _pauses = 0;

  /// Whether the source knows that this is paused.
  var _isSourcePaused = false;

  /// Whether a callback of the program runs, which must return before the next.
  var _isBusy = false;
  var _isScheduled = false;

  /// Whether no more events come: after the done event and after [cancel].
  var _isOver = false;
  Future<void>? _canceled;

  /// Tells the source of the events what the listener wants.
  void _pauseSource() {}
  void _resumeSource() {}
  Future<void>? _cancelSource() => null;

  @override
  bool get isPaused => _pauses > 0 && !_isOver;

  @override
  void onData(void Function(T data)? handleData) => _onData = handleData == null
      ? null
      : _zone.registerUnaryCallback<void, T>(handleData);

  @override
  void onError(Function? handleError) => _onError = handleError == null
      ? null
      : _registerErrorHandler(_zone, handleError);

  @override
  void onDone(void Function()? handleDone) => _onDone = handleDone == null
      ? null
      : _zone.registerCallback<void>(handleDone);

  // Sources that act at once call these three.

  void _add(T value) => _give(_Event(_EventKind.data, value, null));

  void _addError(AsyncError error) =>
      _give(_Event(_EventKind.error, null, error));

  void _close() => _give(_Event(_EventKind.done, null, null));

  void _give(_Event<T> event) => _isBusy || _pauses > 0 || !_waiting.isEmpty
      ? _put(event)
      : _deliver(event);

  /// Keeps [event] for a later microtask.
  void _put(_Event<T> event) {
    if (_isOver) return;
    _waiting.add(event);
    _schedule();
  }

  void _schedule() {
    if (_isScheduled || _isOver || _pauses > 0) return;
    _isScheduled = true;
    _enqueue(_zone, this);
  }

  /// Whether [_next] has something to deliver.
  bool get _hasNext => !_waiting.isEmpty;

  void _next() => _deliver(_waiting.take());

  @override
  void run() {
    _isScheduled = false;
    if (_isOver || _pauses > 0) return;
    _next();
    if (_hasNext) _schedule();
  }

  void _deliver(_Event<T> event) {
    if (_isOver) return;
    switch (event.kind) {
      case .data:
        final onData = _onData;
        if (onData == null) return;
        _isBusy = true;
        _zone.runUnaryGuarded(onData, event.value as T);
        _isBusy = false;
        _tellSource();
      case .error:
        if (!_cancelsOnError) return _deliverError(event.error!);
        _afterCancel(this, () => _deliverError(event.error!));
      case .done:
        _afterCancel(this, () {
          final onDone = _onDone;
          if (onDone != null) _call(onDone);
        });
    }
  }

  void _deliverError(AsyncError error) {
    final onError = _onError;
    onError == null
        ? _zone.handleUncaughtError(error.error, error.stackTrace)
        : _call(() => _callErrorHandler<void>(_zone, onError, error));
  }

  /// Runs a callback of the program, and then passes on what it did.
  void _call(void Function() callback) {
    _isBusy = true;
    _zone.runGuarded(callback);
    _isBusy = false;
    _tellSource();
  }

  /// Pauses the source with the listener. Resumes it once the events that
  /// waited are delivered.
  void _tellSource() {
    while (!_isBusy && !_isOver) {
      final pause = _pauses > 0 || _isSourcePaused && !_waiting.isEmpty;
      if (pause == _isSourcePaused) return;
      _isSourcePaused = pause;
      _isBusy = true;
      pause ? _pauseSource() : _resumeSource();
      _isBusy = false;
    }
  }

  @override
  void pause([Future<void>? resumeSignal]) {
    if (_isOver) return;
    _pauses++;
    resumeSignal?.whenComplete(resume as FutureOr<void> Function());
    _tellSource();
  }

  @override
  void resume() {
    if (_isOver || _pauses == 0 || --_pauses > 0) return;
    if (_hasNext) _schedule();
    _tellSource();
  }

  @override
  Future<void> cancel() {
    if (!_isOver) {
      _isOver = true;
      _waiting = _Events();
      _canceled = _cancelSource();
    }
    return _canceled ?? _Future.valued(null);
  }

  @override
  Future<E> asFuture<E>([E? futureValue]) {
    final value = futureValue as E;
    final result = _Future<E>();
    _onDone = () => result._finish(value);
    _onError = (Object error, StackTrace stackTrace) =>
        _afterCancel(this, () => result._fail(AsyncError(error, stackTrace)));
    return result;
  }
}

/// Cancels [subscription] and calls [callback] once its source is done with
/// that.
void _afterCancel(
  StreamSubscription<Object?> subscription,
  void Function() callback,
) {
  final canceled = subscription.cancel();
  canceled is _Future<void> && canceled._state == _hasValue
      ? callback()
      : _watch<void>(canceled, (_) => callback(), (_) => callback());
}
