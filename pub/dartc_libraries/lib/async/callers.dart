part of 'async.dart';

// Who waits for a body, for a stack trace. A program whose traces only name
// functions has `no_callers.dart` instead.

/// Lets [body] go on with [passed]. The compiler calls it instead of `resume`
/// in [waiter], a [_Waiting] or a [_Generator].
// ignore: unused_element
R _resumed<A, R>(Object waiter, Suspended<A, R> body, A passed) {
  final before = waitingBodies;
  waitingBodies = () => _awaiting(
    waiter is _Waiting
        ? waiter._result
        : _readerOf(waiter as _Generator<Object?>),
  );
  try {
    return body.resume(passed);
  } finally {
    waitingBodies = before;
  }
}

/// What the listener of [generator] waits for, if it does with `await for`.
_Future<Object?>? _readerOf(_Generator<Object?> generator) =>
    switch (generator._reader) {
      final _LoopEvents<Object?> events => events._future,
      _ => null,
    };

/// A [_Watcher] whose callbacks complete [_leadsTo], where a trace goes on.
final class _LeadingWatcher<T>(
  super._onValue,
  super._onError,
  final _Future<Object?> _leadsTo,
) extends _Watcher<T>;

/// Calls back in the current zone when [future] is done. If the callbacks
/// complete another one, that is [leadsTo].
void _watch<T>(
  Future<T> future,
  void Function(T value) onValue,
  void Function(AsyncError error) onError, [
  _Future<Object?>? leadsTo,
]) => future is _Future<T>
    ? future._listen(
        leadsTo == null
            ? _Watcher(onValue, onError)
            : _LeadingWatcher(onValue, onError, leadsTo),
      )
    : future.then<void>(
        onValue as FutureOr<void> Function(T),
        onError: (Object error, StackTrace stackTrace) =>
            onError(AsyncError(error, stackTrace)),
      );

/// The callers of a body that completes [future], as [waitingBodies] gives
/// them. They are found from the future that each one completes: by the newest
/// that listens to it. Each throw looks for them, so a long way ends early.
List<int> _awaiting(_Future<Object?>? future) {
  final found = <int>[];
  // Waits that can never end can close a circle, and only at a combinator, the
  // one thing that completes a future from more than one source.
  final combined = <_Future<Object?>>[];
  for (var left = 256; future != null && left > 0; left--) {
    switch (future._listeners) {
      case final _Waiting waiting:
        _addStop(found, waiting._body);
        future = waiting._result;
      case final _Follower<Object?> follower:
        future = follower._target;
      case final _Handler<Object?> handler:
        future = handler._target;
      case final _LeadingWatcher<Object?> watcher:
        final to = watcher._leadsTo;
        if (combined.contains(to)) return found;
        combined.add(future = to);
      case final _GeneratorWait wait:
        _addStop(found, wait._generator._source!._body);
        future = _readerOf(wait._generator);
      default:
        future = null;
    }
  }
  return found;
}

void _addStop<A, R>(List<int> found, Suspended<A, R> body) => found
  ..add(resumeAddress(body))
  ..add(stateWord(body) & 0xffffffff);
