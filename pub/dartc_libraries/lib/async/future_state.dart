part of 'async.dart';

/// Nothing is known about the result.
const _pending = 0;

/// The result will be that of another future.
const _following = 1;

/// The result is known, and a microtask will tell those who listen by then.
const _valueWaits = 2;
const _errorWaits = 3;

/// The result is known, and each new listener gets a microtask of its own.
const _hasValue = 4;
const _hasError = 5;

/// Nothing is known about the result, and the body that has it as its own stops
/// only until its next turn. Whoever made the body go on sees this at once.
const _resting = -1;

/// For who has nothing to wait for. No zone can hold that up.
final _nothing = _Future<void>.ended();

/// The state of a future and those who wait for it.
///
/// As a task it tells its listeners the result.
final class _Future<T> extends Task implements Future<T> {
  new() : this.within(Zone._current);

  new within(this._zone);

  new valued(T value)
    : _zone = Zone._current,
      _value = value,
      _state = _hasValue;

  /// As [_nothing].
  new ended() : _zone = Zone.root, _state = _hasValue;

  final Zone _zone;
  var _state = _pending;
  AsyncError? _error;

  /// The listeners that wait, last first.
  _Listener? _listeners;

  /// Whether the error of this future is no surprise to anybody.
  var _isHandled = false;

  /// The last field, so that the others have one place whatever [T] is.
  T? _value;

  /// Whether the result, or where it will come from, is decided.
  bool get _isSettled => _state != _pending;

  bool get _isFailed => _state == _hasError;

  // Every method below that settles this future does so once.

  void _finish(T value) {
    _value = value;
    _state = _hasValue;
    _tell(this);
  }

  void _fail(AsyncError error) {
    _error = error;
    _state = _hasError;
    _tell(this);
  }

  void _failLater(AsyncError error) {
    _error = error;
    _state = _errorWaits;
    _enqueue(_zone, this);
  }

  /// Completes with [result] and tells the listeners, in a microtask if
  /// [later].
  void _settle(Object? result, {required bool later}) {
    if (!_accept(result)) return;
    if (!later) return _tell(this);
    _state = _isFailed ? _errorWaits : _valueWaits;
    _enqueue(_zone, this);
  }

  void _compute(FutureOr<T> Function() computation) {
    final Object? result;
    try {
      result = computation();
    } catch (error, stackTrace) {
      return _fail(_intercept(Zone._current, error, stackTrace));
    }
    _settle(result, later: false);
  }

  /// Takes over [result], a [FutureOr] of [T]. Returns whether it is known by
  /// now, so that the caller must tell the listeners.
  bool _accept(Object? result) {
    if (result is Future<T>) return _follow(result);
    _value = result as T;
    _state = _hasValue;
    return true;
  }

  bool _follow(Future<T> other) {
    if (identical(other, this)) {
      _error = AsyncError(
        UnsupportedError('A future cannot complete with itself'),
        StackTrace.current,
      );
      _state = _hasError;
      return true;
    }
    _state = _following;
    if (other is _Future<T>) {
      if (other._state == _hasValue ||
          other._isFailed && other._zone.inSameErrorZone(_zone)) {
        _copy(other);
        return true;
      }
      other._listen(_Follower(this));
    } else {
      try {
        _watchWithin(_zone, other, (value) => _finish(value as T), _fail);
      } catch (error, stackTrace) {
        _failLater(AsyncError(error, stackTrace));
      }
    }
    return false;
  }

  /// Takes over the result of [other], which is known.
  void _copy(_Future<T> other) {
    _state = other._state;
    _error = other._error;
    _value = other._value;
  }

  void _listen(_Listener listener) {
    if (_state < _hasValue) {
      listener.next = _listeners;
      _listeners = listener;
    } else {
      listener._follow(this);
    }
  }

  @override
  void run() {
    _state += _hasValue - _valueWaits;
    _tell(this);
  }

  @override
  Future<R> then<R>(
    FutureOr<R> Function(T value) onValue, {
    Function? onError,
  }) {
    final zone = Zone._current;
    final target = _Future<R>();
    _listen(
      _Then<T, R>(
        target,
        zone.registerUnaryCallback(onValue),
        onError == null ? null : _registerErrorHandler(zone, onError),
      ),
    );
    return target;
  }

  @override
  Future<T> catchError(Function onError, {bool Function(Object error)? test}) {
    final zone = Zone._current;
    final target = _Future<T>();
    _listen(
      _CatchError(
        target,
        _registerErrorHandler(zone, onError),
        test == null ? null : zone.registerUnaryCallback(test),
      ),
    );
    return target;
  }

  @override
  Future<T> whenComplete(FutureOr<void> Function() action) {
    final target = _Future<T>();
    _listen(_WhenComplete(target, target._zone.registerCallback(action)));
    return target;
  }

  @override
  Stream<T> asStream() => Stream.fromFuture(this);

  @override
  Future<T> timeout(Duration timeLimit, {FutureOr<T> Function()? onTimeout}) {
    final result = _Future<T>();
    final zone = result._zone;
    final stackTrace = StackTrace.current;
    final late = onTimeout == null ? null : zone.registerCallback(onTimeout);
    final timer = Timer(
      timeLimit,
      () => late == null
          ? result._fail(
              AsyncError(
                TimeoutException('Future not completed', timeLimit),
                stackTrace,
              ),
            )
          : result._compute(() => zone.run(late)),
    );
    _watch(
      this,
      (value) {
        if (!timer.isActive) return;
        timer.cancel();
        result._finish(value);
      },
      (error) {
        if (!timer.isActive) return;
        timer.cancel();
        result._fail(error);
      },
      result,
    );
    return result;
  }
}
