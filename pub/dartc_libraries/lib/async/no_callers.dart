part of 'async.dart';

// Instead of `callers.dart` in a program whose traces only name functions.

void _watch<T>(
  Future<T> future,
  void Function(T value) onValue,
  void Function(AsyncError error) onError, [
  _Future<Object?>? leadsTo,
]) => future is _Future<T>
    ? future._listen(_Watcher(onValue, onError))
    : future.then<void>(
        onValue as FutureOr<void> Function(T),
        onError: (Object error, StackTrace stackTrace) =>
            onError(AsyncError(error, stackTrace)),
      );
