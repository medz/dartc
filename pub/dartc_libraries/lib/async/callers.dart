part of 'async.dart';

// Who waits for a body, for a stack trace. Only a program that records traces
// runs any of this.

/// The callers of a body that completes [future], as [ResumedBody.callers] has
/// them. They are found from the future that each one completes: by the newest
/// that listens to it.
List<int> _awaiting(_Future<Object?>? future) {
  final found = <int>[];
  // Waits that can never end can close a circle, and only at a combinator, the
  // one thing that completes a future from more than one source.
  final combined = <_Future<Object?>>[];
  while (future != null) {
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
  // A trace looks up the byte before an address.
  ..add(resumeAddress(body) + 1)
  ..add(stateWord(body) & 0xffffffff);
