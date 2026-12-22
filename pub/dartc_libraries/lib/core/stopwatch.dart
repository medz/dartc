part of 'core.dart';

/// Measures time in nanoseconds of the monotonic clock.
class Stopwatch {
  /// When the watch started, moved forward by the time it was stopped.
  int _start = 0;

  /// When it stopped, or null while it runs.
  int? _stop = 0;

  int get frequency => 1000000000;
  bool get isRunning => _stop == null;

  void start() {
    final stopped = _stop;
    if (stopped == null) return;
    _start += monotonicNanoseconds() - stopped;
    _stop = null;
  }

  void stop() {
    _stop ??= monotonicNanoseconds();
  }

  void reset() {
    _start = _stop ?? monotonicNanoseconds();
  }

  int get elapsedTicks => (_stop ?? monotonicNanoseconds()) - _start;
  int get elapsedMicroseconds => elapsedTicks ~/ 1000;
  int get elapsedMilliseconds => elapsedTicks ~/ 1000000;
  Duration get elapsed => Duration(microseconds: elapsedMicroseconds);
}
