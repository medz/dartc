part of 'async.dart';

/// Completes a future that it makes.
abstract interface class Completer<T> {
  factory() = _Completer<T>;
  factory sync() = _SyncCompleter<T>;

  Future<T> get future;
  void complete([FutureOr<T>? value]);
  void completeError(Object error, [StackTrace? stackTrace]);
  bool get isCompleted;
}

final class _Completer<T>() implements Completer<T> {
  final _future = _Future<T>();

  @override
  Future<T> get future => _future;

  @override
  bool get isCompleted => _future._isSettled;

  @override
  void complete([FutureOr<T>? value]) {
    _checkPending();
    _future._settle(value as FutureOr<T>, later: true);
  }

  @override
  void completeError(Object error, [StackTrace? stackTrace]) {
    _checkPending();
    _future._failLater(_intercept(Zone._current, error, stackTrace));
  }

  void _checkPending() {
    if (isCompleted) throw StateError('Future already completed');
  }
}

/// Runs the listeners of its future before it returns.
final class _SyncCompleter<T>() extends _Completer<T> {
  @override
  void complete([FutureOr<T>? value]) {
    _checkPending();
    _future._settle(value as FutureOr<T>, later: false);
  }

  @override
  void completeError(Object error, [StackTrace? stackTrace]) {
    _checkPending();
    _future._fail(_intercept(Zone._current, error, stackTrace));
  }
}
