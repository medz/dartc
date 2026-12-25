part of 'async.dart';

/// Runs [callback] in the current zone before any event, once the code that
/// runs now is done.
void scheduleMicrotask(void Function() callback) {
  final zone = Zone._current;
  // A handler can call it from anywhere. The root zone runs it in this one.
  zone.scheduleMicrotask(
    zone._interceptsMicrotasks
        ? zone.bindCallbackGuarded(callback)
        : zone.registerCallback(callback),
  );
}

/// A callback that waits for its turn.
final class _Microtask(final Zone _zone, final void Function() _callback)
    extends Task {
  @override
  void run() => _zone._start(_callback);
}

/// Runs [task] later, as a microtask of [zone].
void _enqueue(Zone zone, Task task) {
  if (zone._interceptsMicrotasks) {
    rare();
    return _offer(zone, task);
  }
  schedule(task);
}

/// Lets the handlers of [zone] decide when [task] runs.
void _offer(Zone zone, Task task) {
  zone.scheduleMicrotask(() => task.run());
}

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
