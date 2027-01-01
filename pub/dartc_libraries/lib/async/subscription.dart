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
base mixin class _Events<T>() {
  _Event<T>? _firstEvent;
  _Event<T>? _lastEvent;

  bool get _hasEvent => _firstEvent != null;

  void _keepEvent(_Event<T> event) {
    final last = _lastEvent;
    last == null ? _firstEvent = event : last.next = event;
    _lastEvent = event;
  }

  _Event<T> _takeEvent() {
    final event = _firstEvent!;
    if ((_firstEvent = event.next) == null) _lastEvent = null;
    return event;
  }

  void _dropEvents() => _firstEvent = _lastEvent = null;

  /// Takes the events of [other] in place of its own.
  void _takeOver(_Events<T> other) {
    _firstEvent = other._firstEvent;
    _lastEvent = other._lastEvent;
    other._dropEvents();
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
) extends Task with _Events<T> implements StreamSubscription<T> {
  this {
    this.onData(onData);
    this.onError(onError);
    this.onDone(onDone);
  }

  final Zone _zone = Zone._current;
  void Function(T event)? _onData;
  Function? _onError;
  void Function()? _onDone;

  /// What [_onData] only passes each event on to, if there is such a reader.
  /// It has no callback of the program, so zones have nothing to see.
  _StreamIterator<T>? _reader;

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

  /// Whether a source outside of this makes the events. Only that has to know
  /// of pauses.
  bool get _hasSource => false;

  /// Tells the source of the events what the listener wants.
  void _pauseSource() {}
  void _resumeSource() {}
  Future<void>? _cancelSource() => null;

  @override
  bool get isPaused => _pauses > 0 && !_isOver;

  @override
  void onData(void Function(T data)? handleData) {
    _reader = null;
    _onData = handleData == null
        ? null
        : _zone.registerUnaryCallback<void, T>(handleData);
  }

  /// Gives the data events to [reader] if they go to [onData], which only passes
  /// them on. A stream of the program or a zone can put a callback in between,
  /// and [reader] can be one of a supertype.
  void _readBy(_StreamIterator<Object?> reader, Function onData) {
    if (reader is _StreamIterator<T> && identical(_onData, onData)) {
      _reader = reader;
    }
  }

  @override
  void onError(Function? handleError) => _onError = handleError == null
      ? null
      : _registerErrorHandler(_zone, handleError);

  @override
  void onDone(void Function()? handleDone) => _onDone = handleDone == null
      ? null
      : _zone.registerCallback<void>(handleDone);

  // Sources that act at once call these three.

  void _add(T value) => _mustWait
      ? _put(_Event(_EventKind.data, value, null))
      : _deliverData(value);

  void _addError(AsyncError error) =>
      _give(_Event(_EventKind.error, null, error));

  void _close() => _give(_Event(_EventKind.done, null, null));

  /// Whether an event of now has to come after others or a pause.
  bool get _mustWait => _isBusy || _pauses > 0 || _hasEvent;

  void _give(_Event<T> event) => _mustWait ? _put(event) : _deliver(event);

  /// Keeps [event] for a later microtask.
  void _put(_Event<T> event) {
    if (_isOver) return;
    _keepEvent(event);
    _schedule();
  }

  /// Who sends the event, resumes or listens decides when this runs. The zone
  /// of the listener only runs the callbacks.
  void _schedule() {
    if (_isScheduled || _isOver || _pauses > 0) return;
    _isScheduled = true;
    _enqueue(Zone._current, this);
  }

  /// Whether a task of this has something to do.
  bool get _hasNext => _hasEvent;

  void _next() => _deliver(_takeEvent());

  @override
  void run() {
    _isScheduled = false;
    if (_isOver || _pauses > 0) return;
    _next();
    if (_hasNext) _schedule();
  }

  void _deliverData(T value) {
    final onData = _onData;
    if (_isOver || onData == null) return;
    _isBusy = true;
    final reader = _reader;
    if (reader == null) {
      _zone.runUnaryGuarded(onData, value);
    } else if (!reader._accept(value)) {
      _pauses++;
    }
    _isBusy = false;
    _tellSource();
  }

  void _deliver(_Event<T> event) {
    if (_isOver) return;
    switch (event.kind) {
      case .data:
        _deliverData(event.value as T);
      case .error:
        if (!_cancelsOnError) return _deliverError(event.error!);
        _cancelThen(() => _deliverError(event.error!));
      case .done:
        _cancelThen(() {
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
    if (!_hasSource) return;
    while (!_isBusy && !_isOver) {
      final pause = _pauses > 0 || _isSourcePaused && _hasEvent;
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

  /// Cancels this for an event and then calls [callback], at once if an event
  /// did that before.
  void _cancelThen(void Function() callback) =>
      _isOver ? callback() : _zone._enter(() => _afterCancel(this, callback));

  @override
  Future<void> cancel() {
    if (!_isOver) {
      _isOver = true;
      _dropEvents();
      _canceled = _cancelSource();
    }
    return _canceled ?? _Future.ended();
  }

  @override
  Future<E> asFuture<E>([E? futureValue]) {
    final value = futureValue as E;
    final result = _Future<E>();
    _onDone = () => result._finish(value);
    _onError = (Object error, StackTrace stackTrace) =>
        _cancelThen(() => result._fail(AsyncError(error, stackTrace)));
    return result;
  }
}

/// Whether [future] has a value, so that what waits for it can go on at once.
bool _isDone(Future<void> future) =>
    future is _Future<void> && future._state == _hasValue;

/// Runs [finish] after [canceled], whose error belongs to who gets the result.
Future<void> _finishing(Future<void> canceled, void Function() finish) {
  if (!_isDone(canceled)) return canceled.whenComplete(finish);
  finish();
  return canceled;
}

/// Cancels [subscription] and calls [callback] once its source is done with
/// that. Nobody else gets the error of a source that fails to end.
void _afterCancel(
  StreamSubscription<Object?> subscription,
  void Function() callback,
) {
  final canceled = subscription.cancel();
  if (_isDone(canceled)) return callback();
  final zone = Zone._current;
  _watch<void>(canceled, (_) => callback(), (error) {
    callback();
    zone.handleUncaughtError(error.error, error.stackTrace);
  });
}
