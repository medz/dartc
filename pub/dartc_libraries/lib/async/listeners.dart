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

  /// Takes the result of [source] in a microtask.
  void _follow(_Future<Object?> source) {
    _source = source;
    _enqueue(source._zone, this);
  }

  @override
  void run() => _tell(_source!, this);
}

/// Tells the listeners of [source] its result, or only [listener] if that is
/// given. The first comes first, and those of each future that one completes
/// come before the next.
void _tell(_Future<Object?> source, [_Listener? listener]) {
  Task? rest = listener;
  while (true) {
    if (rest == null) {
      final last = source._listeners;
      if (last == null) {
        if (source._isFailed && !source._isHandled) _report(source);
        return;
      }
      source._listeners = null;
      rest = last.next == null ? last : _reversed(last);
    }
    final next = known<_Listener>(rest);
    rest = next.next;
    next.next = null;
    final done = source._isFailed && _isBarred(source, next)
        ? null
        : next._take(source);
    if (rest == null) {
      if (done == null) return;
      source = done;
    } else if (done != null) {
      _tell(done);
    }
  }
}

/// The tasks from [last] on in the other order.
Task _reversed(Task last) {
  Task? first;
  Task? rest = last;
  while (rest != null) {
    final after = rest.next;
    rest.next = first;
    first = rest;
    rest = after;
  }
  return first!;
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
    final waited = _Future<T>.within(_zone);
    _watchWithin(_zone, result, (_) => _tell(waited.._copy(own)), waited._fail);
    return waited as FutureOr<T>;
  }
}

/// Calls back with the result of a future.
base class _Watcher<T>(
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

/// A [_Watcher] in a program that records traces, whose callbacks complete
/// [_leadsTo]. A trace goes on there.
final class _LeadingWatcher<T>(
  super._onValue,
  super._onError,
  final _Future<Object?> _leadsTo,
) extends _Watcher<T>;

/// Like [_watch], where the callbacks complete [leadsTo].
void _watchFor<T>(
  _Future<Object?> leadsTo,
  Future<T> future,
  void Function(T value) onValue,
  void Function(AsyncError error) onError,
) {
  if (readsTraces() && future is _Future<T>) {
    return future._listen(_LeadingWatcher(onValue, onError, leadsTo));
  }
  _watch(future, onValue, onError);
}

/// Like [_watch], but in [zone], which the errors of what a callback of it
/// returned must be able to reach.
void _watchWithin(
  Zone zone,
  Future<Object?> future,
  void Function(Object? value) onValue,
  void Function(AsyncError error) onError,
) => zone._enter(() => _watch(future, onValue, onError));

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
