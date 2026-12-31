part of 'async.dart';

// The compiler calls the functions here for `async` and `await`.
// ignore_for_file: unused_element

/// The body of a function with `async`. First it gets the future of its
/// result. It runs until it has to wait, gives the future that it waits for
/// and gets it back once that is done. It gives [_nextTurn] to go on in a
/// microtask, and null after its last part,
/// which has settled the result unless it threw.
typedef _Body = Suspended<_Future<Object?>, _Future<Object?>?>;

/// Runs [body] up to its first suspension.
Future<T> _begin<T>(_Body body) {
  final result = _Future<T>();
  _Future<Object?>? waited;
  try {
    waited = body.resume(result);
  } catch (error, stackTrace) {
    _threw(result, error, stackTrace);
  }
  if (waited != null) {
    _Waiting(result, body)._waitFor(waited);
  } else if (result._isFailed) {
    // The caller cannot listen before it has the future.
    result._failLater(result._error!);
  }
  return result;
}

/// Settles the [result] of a body that threw.
void _threw(_Future<Object?> result, Object error, StackTrace stackTrace) =>
    result
      .._error = AsyncError(error, stackTrace)
      .._state = _hasError;

/// Goes on with a body when a future is done. One is enough for all that a
/// body waits for, since it waits for one at a time.
final class _Waiting(final _Future<Object?> _result, final _Body _body)
    extends _Listener
    implements ResumedBody {
  @override
  List<int> callers() => _awaiting(_result);

  @override
  Zone get _zone => _result._zone;

  @override
  _Future<Object?>? _take(_Future<Object?> source) {
    final outer = Zone._current;
    Zone._current = _zone;
    final before = readsTraces() ? resumedBody : null;
    if (readsTraces()) resumedBody = this;
    _Future<Object?>? waited;
    try {
      waited = _body.resume(source);
    } catch (error, stackTrace) {
      _threw(_result, error, stackTrace);
    }
    if (readsTraces()) resumedBody = before;
    Zone._current = outer;
    if (waited == null) return _result;
    _waitFor(waited);
    return null;
  }

  void _waitFor(_Future<Object?> waited) {
    if (waited._state != _resting) return waited._listen(this);
    _follow(waited.._state = _pending);
  }
}

/// The future that `await` waits for if the operand is [value].
_Future<T> _awaited<T>(FutureOr<T> value) => value is Future<T>
    ? _awaitedFuture<T>(value as Future<T>)
    : _Future.valued(value as T);

_Future<T> _awaitedFuture<T>(Future<T> value) =>
    value is _Future<T> ? value : (_Future<T>().._follow(value));

/// What `await` waits for if the operand is no future, where [result] is that of
/// the body. The operand stays in the body.
_Future<T> _nextTurn<T>(_Future<T> result) => result.._state = _resting;

/// What `await` gives when [source] is done.
T _received<T>(_Future<T> source) {
  if (source._isFailed) {
    final error = source._error!;
    Error.throwWithStackTrace(error.error, error.stackTrace);
  }
  return source._value as T;
}

/// Settles the [result] of a body that is about to end.
void _returned<T>(_Future<T> result, T value) => result
  .._value = value
  .._state = _hasValue;

/// The body of a function with `async*`. First it gets the subscription that
/// it runs for. It stops after each value that it adds and where it waits, and
/// gives the future that it waits for in the second case.
typedef _StreamBody = Suspended<Object, _Future<Object?>?>;

final class _GeneratedStream<T>(final _StreamBody _body) extends Stream<T> {
  var _wasListened = false;

  @override
  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    if (_wasListened) throw StateError('Stream has already been listened to');
    _wasListened = true;
    return _Generator<T>(this, onData, onError, onDone, cancelOnError ?? false)
      .._schedule();
  }
}

/// Runs a body with `async*` for its one listener. Each task goes on with the
/// body up to its next value, which the listener gets at once.
final class _Generator<T>(
  /// What holds the body, until that has ended. What the body used can be
  /// large, and its end can lead to all the rest of the program.
  var _GeneratedStream<T>? _source,
  super.onData,
  super.onError,
  super.onDone,
  super._cancelsOnError,
) extends _Subscription<T> implements ResumedBody {
  @override
  List<int> callers() => _awaiting(_awaited);

  /// Whether the body stands before its start or after a value. Then only this
  /// makes it go on.
  var _isIdle = true;

  /// The value that the body stopped at, if it did at one.
  T? _yielded;
  var _hasYielded = false;

  /// The stream whose events the body adds as its own, and what tells the body
  /// that there are no more.
  StreamSubscription<T>? _inner;
  _Future<void>? _innerEnd;

  /// What waits after a cancellation for the end of the body.
  _Future<void>? _end;

  late final _GeneratorWait _wait = _GeneratorWait(this);

  @override
  bool get _hasNext => _isIdle || _hasEvent;

  /// A pause holds the body at its next value. So once a resume has let the
  /// body go on, it does, although another pause has come since.
  /// [Yield](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L19643-L19648)
  @override
  void run() {
    if (_hasEvent) {
      rare();
      return super.run();
    }
    _isScheduled = false;
    if (_isIdle) _goOn(this);
  }

  /// What the listener waits for, if it does with `await for`.
  _Future<Object?>? get _awaited => switch (_reader) {
    final _LoopEvents<T> events => events._future,
    _ => null,
  };

  /// Goes on with the body, which gets [passed]: this in a task of its own, or
  /// the future that it waited for.
  void _goOn(Object passed) {
    final outer = Zone._current;
    Zone._current = _zone;
    // The next task goes on at once if nothing comes before it.
    while (_step(passed) && identical(passed, this) && _isAlone) {}
    Zone._current = outer;
    if (_isIdle && _pauses == 0) _schedule();
  }

  /// Whether a task that this schedules is the next one to run. An event that
  /// waits and a cancellation have scheduled theirs.
  bool get _isAlone =>
      !hasTasks && _pauses == 0 && !_zone._interceptsMicrotasks;

  /// Goes on with the body, which gets [passed]. Returns whether it stands
  /// after a value.
  bool _step(Object passed) {
    final before = readsTraces() ? resumedBody : null;
    if (readsTraces()) resumedBody = this;
    _Future<Object?>? waited;
    try {
      do {
        _isIdle = false;
        waited = _source!._body.resume(passed);
        passed = this;
        // The body goes on by itself after a cancellation.
      } while (_isIdle && _isOver);
    } catch (error, stackTrace) {
      if (readsTraces()) resumedBody = before;
      _failed(AsyncError(error, stackTrace));
      return false;
    }
    if (readsTraces()) resumedBody = before;
    if (waited != null) {
      waited._listen(_wait);
      return false;
    }
    if (!_isIdle) {
      _finish();
      return false;
    }
    if (!_hasYielded) return false;
    final value = _yielded as T;
    _hasYielded = false;
    _yielded = null;
    // No callback of the listener runs now, and nothing outside of the body
    // has to know what the listener does.
    if (_pauses > 0 || _hasEvent) {
      _put(_Event(.data, value, null));
    } else if (_reader case final reader?) {
      if (!reader._accept(value)) _pauses++;
    } else {
      _deliverData(value);
    }
    return true;
  }

  /// The body threw.
  void _failed(AsyncError failure) {
    _source = null;
    final end = _end;
    if (end != null) return end._fail(failure);
    _addError(failure);
    _close();
  }

  /// The body has ended.
  void _finish() {
    _source = null;
    final end = _end;
    end == null ? _close() : end._finish(null);
  }

  @override
  bool get _hasSource => _inner != null;

  @override
  void _pauseSource() => _inner?.pause();

  @override
  void _resumeSource() => _inner?.resume();

  @override
  Future<void>? _cancelSource() {
    // The done event also cancels.
    if (_source == null) return null;
    final inner = _inner;
    if (inner != null) {
      _inner = null;
      final end = _innerEnd!;
      _watch<void>(inner.cancel(), (_) => end._finish(null), end._fail);
    } else if (_isIdle && !_isScheduled) {
      _isScheduled = true;
      _enqueue(_zone, this);
    }
    return _end = _Future<void>();
  }
}

/// Goes on with the body of a generator when a future is done.
final class _GeneratorWait(final _Generator<Object?> _generator)
    extends _Listener {
  @override
  Zone get _zone => _generator._zone;

  @override
  _Future<Object?>? _take(_Future<Object?> source) {
    _generator._goOn(source);
    return null;
  }
}

/// Adds [value] to the stream of [generator]. The body must stop then.
void _yieldValue<T>(_Generator<T> generator, T value) => generator
  .._isIdle = true
  .._hasYielded = true
  .._yielded = value;

/// Whether the body must stop before it adds a stream. Then it goes on when
/// the listener is not paused any more or has canceled.
bool _stopsFirst<T>(_Generator<T> generator) =>
    generator._isIdle = generator._pauses > 0 && !generator._isOver;

/// Adds the events of [stream] to the stream of [generator]. The body waits
/// for the end of [stream].
_Future<void> _yieldAll<T>(_Generator<T> generator, Stream<T> stream) {
  final end = generator._innerEnd = _Future<void>();
  generator._inner = stream.listen(
    generator._add,
    onError: (Object error, StackTrace stackTrace) =>
        generator._addError(AsyncError(error, stackTrace)),
    onDone: () {
      generator._inner = null;
      end._finish(null);
    },
  );
  return end;
}

/// The events of an `await for`. Its body waits for one at a time and alone
/// sees the future of the next, so one future serves them all.
final class _LoopEvents<T>(super._stream) extends _StreamIterator<T> {
  final _future = _Future<bool>.valued(true);

  /// Only the body waits for [_future], and it reads the result only after the
  /// last event.
  @override
  bool _accept(T value) {
    _value = value;
    final waiter = _future._listeners;
    if (waiter == null) {
      // A stream of the program can give an event before the body waits.
      _take()?._state = _hasValue;
      return false;
    }
    _next = null;
    _future._listeners = null;
    final ended = waiter._take(_future);
    if (ended != null) _tell(ended);
    return _next != null || _isOver;
  }
}

/// The future that `await for` waits for before each round.
_Future<bool> _nextRound<T>(_LoopEvents<T> events) =>
    events._ask(events._future.._state = _pending);
