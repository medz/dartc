part of 'async.dart';

// Who waits for a body, for a stack trace. Only a program that records traces
// runs any of this.

/// The callers of a body that completes [future], as [ResumedBody.callers] has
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
        future = wait._generator._awaited;
      default:
        future = null;
    }
  }
  return found;
}

void _addStop<A, R>(List<int> found, Suspended<A, R> body) => found
  ..add(resumeAddress(body))
  ..add(stateWord(body) & 0xffffffff);
