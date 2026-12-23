part of 'async.dart';

/// Waits for the result of a future.
///
/// Its queue is the listeners of a pending future. As a task it takes the
/// result of a future that was done before it came.
abstract base class _Listener() extends Task {
  _Future<Object?>? _source;

  /// The zone that errors must be able to reach.
  Zone get _zone;

  /// Handles the result of [source]. Returns a future that has its own result
  /// now, and must tell its listeners.
  _Future<Object?>? _take(_Future<Object?> source);

  @override
  void run() => _pass(_source!, this);
}

/// Tells the listeners of [future] its result, and those of each future that
/// they complete.
void _tell(_Future<Object?> future) {
  var source = future;
  while (true) {
    final last = source._listeners;
    if (last == null) {
      if (source._isFailed && !source._isHandled) _report(source);
      return;
    }
    source._listeners = null;
    final earlier = last.next;
    if (earlier != null) {
      last.next = null;
      _tellEarlier(source, earlier);
    }
    final done = source._isFailed && _isBarred(source, last)
        ? null
        : last._take(source);
    if (done == null) return;
    source = done;
  }
}

/// Tells [last] and those that came before it, first first.
void _tellEarlier(_Future<Object?> source, Task last) {
  Task? first;
  Task? rest = last;
  while (rest != null) {
    final after = rest.next;
    rest.next = first;
    first = rest;
    rest = after;
  }
  while (first != null) {
    final after = first.next;
    first.next = null;
    _pass(source, first as _Listener);
    first = after;
  }
}

/// Gives [listener] the result of [source], and tells those who wait for what
/// this completes.
void _pass(_Future<Object?> source, _Listener listener) {
  if (source._isFailed && _isBarred(source, listener)) return;
  final done = listener._take(source);
  if (done != null) _tell(done);
}

/// Whether the error of [source] must not reach [listener]. Then it is
/// reported.
bool _isBarred(_Future<Object?> source, _Listener listener) {
  if (source._zone.inSameErrorZone(listener._zone)) return false;
  _report(source);
  return true;
}

void _report(_Future<Object?> source) {
  final error = source._error!;
  source._zone.handleUncaughtError(error.error, error.stackTrace);
}

/// Gives a future the result of another one.
final class _Follower<T>(final _Future<T> _target) extends _Listener {
  @override
  Zone get _zone => _target._zone;

  @override
  _Future<Object?> _take(_Future<Object?> source) =>
      _target.._copy(source as _Future<T>);
}

/// Gives a future the result of a callback.
abstract base class _Handler<R>(final _Future<R> _target) extends _Listener {
  @override
  Zone get _zone => _target._zone;

  /// Whether the callback wants the result of [source] and not the target.
  bool _handles(_Future<Object?> source);

  FutureOr<R> _handle(_Future<Object?> source);

  /// Gives the target the result that this does not handle.
  void _forward(_Future<Object?> source) => _target
    .._error = source._error
    .._state = _hasError;

  @override
  _Future<Object?>? _take(_Future<Object?> source) {
    try {
      if (!_handles(source)) {
        _forward(source);
        return _target;
      }
      return _target._accept(_handle(source)) ? _target : null;
    } catch (error, stackTrace) {
      final cause = source._error;
      return _target
        .._error = cause != null && identical(error, cause.error)
            ? cause
            : AsyncError(error, stackTrace)
        .._state = _hasError;
    }
  }
}

final class _Then<S, R>(
  super._target,
  final FutureOr<R> Function(S value) _onValue,
  final Function? _onError,
) extends _Handler<R> {
  @override
  bool _handles(_Future<Object?> source) =>
      !source._isFailed || _onError != null;

  @override
  FutureOr<R> _handle(_Future<Object?> source) => source._isFailed
      ? _callErrorHandler<R>(_zone, _onError!, source._error!)
      : _zone.runUnary(_onValue, source._value as S);
}

final class _CatchError<T>(
  super._target,
  final Function _onError,
  final bool Function(Object error)? _test,
) extends _Handler<T> {
  @override
  bool _handles(_Future<Object?> source) {
    if (!source._isFailed) return false;
    final test = _test;
    return test == null || _zone.runUnary(test, source._error!.error);
  }

  @override
  void _forward(_Future<Object?> source) => _target._copy(source as _Future<T>);

  @override
  FutureOr<T> _handle(_Future<Object?> source) =>
      _callErrorHandler<T>(_zone, _onError, source._error!);
}

final class _WhenComplete<T>(
  super._target,
  final FutureOr<void> Function() _action,
) extends _Handler<T> {
  @override
  bool _handles(_Future<Object?> source) => true;

  @override
  FutureOr<T> _handle(_Future<Object?> source) {
    final result = _zone.run<Object?>(_action);
    final own = source as _Future<T>;
    if (result is! Future<Object?>) return own as FutureOr<T>;
    final waited = _Future<T>();
    _watch(result, (_) => _tell(waited.._copy(own)), waited._fail);
    return waited as FutureOr<T>;
  }
}

/// Calls back with the result of a future.
final class _Watcher<T>(
  final void Function(T value) _onValue,
  final void Function(AsyncError error) _onError,
) extends _Listener {
  @override
  final Zone _zone = Zone._current;

  @override
  _Future<Object?>? _take(_Future<Object?> source) {
    source._isFailed
        ? _zone.runUnaryGuarded(_onError, source._error!)
        : _zone.runUnaryGuarded(_onValue, source._value as T);
    return null;
  }
}

/// Calls back in the current zone when [future] is done.
void _watch<T>(
  Future<T> future,
  void Function(T value) onValue,
  void Function(AsyncError error) onError,
) => future is _Future<T>
    ? future._listen(_Watcher(onValue, onError))
    : future.then<void>(
        onValue as FutureOr<void> Function(T),
        onError: (Object error, StackTrace stackTrace) =>
            onError(AsyncError(error, stackTrace)),
      );

ArgumentError _badErrorHandler(Function onError) => ArgumentError.value(
  onError,
  'onError',
  'must accept an error, or an error and a stack trace',
);

Function _registerErrorHandler(Zone zone, Function onError) =>
    switch (onError) {
      dynamic Function(Object, StackTrace) both => zone.registerBinaryCallback(
        both,
      ),
      dynamic Function(Object) one => zone.registerUnaryCallback(one),
      _ => throw _badErrorHandler(onError),
    };

FutureOr<R> _callErrorHandler<R>(
  Zone zone,
  Function onError,
  AsyncError error,
) => switch (onError) {
  dynamic Function(Object, StackTrace) both => zone.runBinary(
    both,
    error.error,
    error.stackTrace,
  ),
  dynamic Function(Object) one => zone.runUnary(one, error.error),
  _ => throw _badErrorHandler(onError),
} as FutureOr<R>;
