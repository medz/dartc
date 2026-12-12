/// Work with files that is asked for and ends later.
abstract class IoTask() {
  /// The file that has to be ready, or -1.
  int get file => -1;

  /// Whether it has to be ready for writing.
  bool get isWriting => false;

  /// Whether the program waits for this task before exiting.
  bool get keepsAlive => true;

  /// Does some of it. Returns whether that was all.
  bool advance();

  /// Releases resources when the isolate ends before this work completes.
  void end() {}
}

/// Pending I/O and how much of it can run in an event-loop turn.
abstract class IoQueue() {
  final List<IoTask> _waiting = [];

  /// The prefix eligible this turn. New or requeued work goes after it.
  int _remaining = 0;

  void add(IoTask task) => _waiting.add(task);

  void remove(IoTask task) {
    final index = _waiting.indexOf(task);
    if (index < 0) return;
    _waiting.removeAt(index);
    if (index < _remaining) _remaining--;
  }

  /// How many keep the program going besides what waits.
  int keepers = 0;

  bool get keepsAlive => keepers > 0 || _waiting.any((task) => task.keepsAlive);

  // A task or its microtasks can queue new I/O. Finish only this turn's
  // ready work before the other sources and timers get a turn.
  int get happened => _remaining = _waiting.length;

  bool runOne() {
    if (_remaining == 0) return false;
    final first = _waiting.first.file < 0
        ? 0
        : firstReady(_waiting, _remaining, 0);
    if (first < 0) return false;
    _remaining--;
    final task = _waiting.removeAt(first);
    if (task.advance()) return true;
    _waiting.add(task);
    return task.file >= 0;
  }

  void wait(int microseconds) {
    // A child without a waitable descriptor is checked with waitpid.
    const retry = 2000;
    final canWaitLong = microseconds < 0 || microseconds > retry;
    firstReady(
      _waiting,
      _waiting.length,
      canWaitLong && _waiting.any((task) => task.file < 0)
          ? retry
          : microseconds,
    );
  }

  void end() {
    for (final task in _waiting) {
      task.end();
    }
    _waiting.clear();
    _remaining = 0;
  }

  /// Index of the first ready task in the given prefix, or -1.
  ///
  /// Polls the host without modifying [tasks]. A negative [microseconds]
  /// requests an unbounded wait.
  int firstReady(List<IoTask> tasks, int length, int microseconds);
}
