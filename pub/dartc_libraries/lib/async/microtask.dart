part of 'async.dart';

/// Runs [callback] in the current zone before any event, once the code that
/// runs now is done.
void scheduleMicrotask(void Function() callback) {
  final zone = Zone._current;
  zone.scheduleMicrotask(
    identical(zone, Zone.root) ? callback : zone.bindCallbackGuarded(callback),
  );
}

/// A callback that waits for its turn.
final class _Microtask(final Zone _zone, final void Function() _callback)
    extends Task {
  @override
  void run() => _zone._start(_callback);
}

/// Runs [task] later, as a microtask of [zone].
void _enqueue(Zone zone, Task task) => zone._interceptsMicrotasks
    ? zone.scheduleMicrotask(task.run)
    : schedule(task);

/// Reports an error that nobody handled, once no code of the program is left on
/// the stack that could catch it. The program ends unless [onUncaughtError]
/// says otherwise.
final class _Failure(final AsyncError _error) extends Task {
  @override
  void run() {
    final AsyncError(:error, :stackTrace) = _error;
    if (onUncaughtError?.call(error, stackTrace) ?? false) return;
    Error.throwWithStackTrace(error, stackTrace);
  }
}
