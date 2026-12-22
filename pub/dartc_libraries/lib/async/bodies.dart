part of 'async.dart';

// The compiler calls the functions here for `async` and `await`.
// ignore_for_file: unused_element

/// The body of a function with `async`. First it gets the future of its
/// result. It runs until it has to wait, gives the future that it waits for
/// and gets it back once that is done. It gives null after its last part,
/// which has settled the result unless it threw.
typedef _Body = Suspended<_Future<Object?>, _Future<Object?>?>;

/// Runs [body] up to its first suspension.
Future<T> _begin<T>(_Body body) {
  final result = _Future<T>();
  final waited = _advance(body, result, result);
  if (waited != null) {
    waited._listen(_Waiting(result, body));
  } else if (result._isFailed) {
    // The caller cannot listen before it has the future.
    result._failLater(result._error!);
  }
  return result;
}

_Future<Object?>? _advance(
  _Body body,
  _Future<Object?> result,
  _Future<Object?> passed,
) {
  try {
    return body.resume(passed);
  } catch (error, stackTrace) {
    result
      .._error = AsyncError(error, stackTrace)
      .._state = _hasError;
    return null;
  }
}

/// Goes on with a body when a future is done. One is enough for all that a
/// body waits for, since it waits for one at a time.
final class _Waiting(final _Future<Object?> _result, final _Body _body)
    extends _Listener {
  @override
  Zone get _zone => _result._zone;

  @override
  _Future<Object?>? _take(_Future<Object?> source) {
    final outer = Zone._current;
    Zone._current = _zone;
    final waited = _advance(_body, _result, source);
    Zone._current = outer;
    if (waited == null) return _result;
    waited._listen(this);
    return null;
  }
}

/// The future that `await` waits for if the operand is [value].
_Future<T> _awaited<T>(FutureOr<T> value) => value is Future<T>
    ? _awaitedFuture<T>(value as Future<T>)
    : _Future.valued(value as T);

_Future<T> _awaitedFuture<T>(Future<T> value) =>
    value is _Future<T> ? value : (_Future<T>().._follow(value));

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
