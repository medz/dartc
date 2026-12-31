part of 'async.dart';

/// The result of a computation that may still run: a [T] or an error.
abstract interface class Future<T> {
  factory(FutureOr<T> Function() computation) {
    final future = _Future<T>();
    Timer.run(() => future._compute(computation));
    return future;
  }

  factory microtask(FutureOr<T> Function() computation) {
    final future = _Future<T>();
    scheduleMicrotask(() => future._compute(computation));
    return future;
  }

  factory sync(FutureOr<T> Function() computation) {
    final Object? result;
    try {
      result = computation();
    } catch (error, stackTrace) {
      return Future.error(error, stackTrace);
    }
    return result is Future<T> ? result : _Future.valued(result as T);
  }

  factory syncValue(T value) => _Future.valued(value);

  factory value([FutureOr<T>? value]) {
    final Object? result = value;
    return result is Future<T>
        ? (_Future<T>().._settle(result, later: true))
        : _Future.valued(result as T);
  }

  factory error(Object error, [StackTrace? stackTrace]) =>
      _Future<T>().._failLater(_intercept(Zone._current, error, stackTrace));

  factory delayed(Duration duration, [FutureOr<T> Function()? computation]) {
    if (computation == null && null is! T) {
      throw ArgumentError.value(
        null,
        'computation',
        'A computation is needed for a type that has no null',
      );
    }
    final future = _Future<T>();
    Timer(
      duration,
      () => computation == null
          ? future._finish(null as T)
          : future._compute(computation),
    );
    return future;
  }

  static Future<void> pause([Duration duration = Duration.zero]) =>
      Future.delayed(duration);

  static Future<List<T>> wait<T>(
    Iterable<Future<T>> futures, {
    bool eagerError = false,
    void Function(T successValue)? cleanUp,
  }) => _Wait<T>(eagerError, cleanUp)._start(futures);

  static Future<T> any<T>(Iterable<Future<T>> futures) {
    final result = _Future<T>();
    for (final future in futures) {
      _watchFor(
        result,
        future,
        (value) {
          if (!result._isSettled) result._finish(value);
        },
        (error) {
          if (!result._isSettled) result._fail(error);
        },
      );
    }
    return result;
  }

  static Future<void> forEach<T>(
    Iterable<T> elements,
    FutureOr Function(T element) action,
  ) {
    final iterator = elements.iterator;
    return doWhile(() {
      if (!iterator.moveNext()) return false as FutureOr<bool>;
      final result = action(iterator.current) as Object?;
      if (result is! Future) return true as FutureOr<bool>;
      final goesOn = _Future<bool>();
      _watchFor<Object?>(
        goesOn,
        result,
        (_) => goesOn._finish(true),
        goesOn._fail,
      );
      return goesOn as FutureOr<bool>;
    });
  }

  static Future<void> doWhile(FutureOr<bool> Function() action) =>
      _Loop(action)._start();

  Future<R> then<R>(FutureOr<R> Function(T value) onValue, {Function? onError});
  Future<T> catchError(Function onError, {bool Function(Object error)? test});
  Future<T> whenComplete(FutureOr<void> Function() action);
  Stream<T> asStream();
  Future<T> timeout(Duration timeLimit, {FutureOr<T> Function()? onTimeout});
}

/// Says that nobody waits for [future] on purpose.
void unawaited(Future<void>? future) {}

extension FutureExtensions<T> on Future<T> {
  Future<T> onError<E extends Object>(
    FutureOr<T> Function(E error, StackTrace stackTrace) handleError, {
    bool Function(E error)? test,
  }) => then<T>(
    // This can be the future of a subtype, which would refuse some results.
    (value) => value,
    onError: (Object error, StackTrace stackTrace) =>
        error is E && (test == null || test(error))
        ? handleError(error, stackTrace)
        : Error.throwWithStackTrace(error, stackTrace),
  );

  void ignore() {
    final self = this;
    self is _Future<T> ? self._isHandled = true : _watch(this, (_) {}, (_) {});
  }
}

class TimeoutException(final String? message, [final Duration? duration])
    implements Exception {
  @override
  String toString() => [
    'TimeoutException',
    if (duration case final duration?) ' after $duration',
    if (message case final message?) ': $message',
  ].join();
}

/// Collects the results of futures in their order.
final class _Wait<T>(
  final bool _eagerError,
  final void Function(T value)? _cleanUp,
) {
  final _result = _Future<List<T>>();

  /// The values so far, or null after an error.
  List<T?>? _values = [];
  AsyncError? _error;

  /// How many futures have not completed, with one more while they start.
  var _left = 1;

  Future<List<T>> _start(Iterable<Future<T>> futures) {
    try {
      for (final future in futures) {
        final index = _left++ - 1;
        _values?.add(null);
        _watchFor(_result, future, (value) => _onValue(index, value), _onError);
      }
    } catch (error, stackTrace) {
      _error ??= AsyncError(error, stackTrace);
    }
    if (_eagerError && _error != null) _result._failLater(_error!);
    _onDone();
    return _result;
  }

  void _onValue(int index, T value) {
    _error == null ? _values![index] = value : _dispose(value);
    _onDone();
  }

  void _onError(AsyncError error) {
    final values = _values;
    _error ??= error;
    _values = null;
    values?.forEach(_dispose);
    if (_eagerError && !_result._isSettled) _result._fail(error);
    _onDone();
  }

  void _dispose(T? value) {
    final cleanUp = _cleanUp;
    if (cleanUp != null && value != null) {
      Zone._current.runUnaryGuarded(cleanUp, value);
    }
  }

  void _onDone() {
    if (--_left > 0 || _result._isSettled) return;
    final error = _error;
    error == null
        ? _result._finish([for (final value in _values!) value as T])
        : _result._failLater(error);
  }
}

/// Calls [_action] again and again until it gives false.
final class _Loop(final FutureOr<bool> Function() _action) {
  final _done = _Future<void>();

  /// [_run] in the zone that the loop started in, whatever completes a future.
  late final void Function(bool) _resume = Zone._current
      .bindUnaryCallbackGuarded(_run);

  Future<void> _start() {
    _resume(true);
    return _done;
  }

  void _run(bool goesOn) {
    try {
      for (Object? last = goesOn; !identical(last, false); last = _action()) {
        if (last is Future<bool>) {
          return _watchFor(_done, last, _resume, _done._fail);
        }
      }
    } catch (error, stackTrace) {
      return _done._failLater(AsyncError(error, stackTrace));
    }
    _done._finish(null);
  }
}
