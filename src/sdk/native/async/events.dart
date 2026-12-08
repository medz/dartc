// What is done after `main`.
import 'dart:_heap/collector.dart' show hasWaiting, releaseWaiting;
import 'dart:_heap/objects.dart' show pause, steadyTime;
import 'dart:_internal' show EventOrder, EventSource;

@patch
void _beforeScheduleMicrotaskCallback() {}

@patch
void _beforeSchedulePriorityCallback() {}

@patch
void Function() _microtaskEntryCallback(_AsyncCallbackEntry entry) =>
    entry.callback;

/// What runs the microtasks, if there are any.
void Function()? _immediate;

@patch
class _AsyncRun {
  @patch
  static void _scheduleImmediate(void callback()) {
    _immediate = callback;
  }
}

void _runImmediate() {
  final callback = _immediate;
  if (callback == null) return;
  _immediate = null;
  callback();
}

/// What else the program waits for.
final List<EventSource> _outside = [];

void _registerEvents(EventSource source) => _outside.add(source);

/// Runs all that is left, until there is nothing to wait for.
void _runEventLoop() {
  while (true) {
    try {
      _runImmediate();
      while (EventOrder.isPaused
          ? _runPaused()
          : _runOutside() || _EventTimer._runNext() || _waitOutside()) {}
      break;
    } catch (error, trace) {
      // What threw ran, so the isolate was not idle.
      _idleSince = 0;
      _handleEventError(error, trace);
    }
  }
  _endEvents();
}

/// A synchronous error from main or a later event obeys the isolate's policy.
void _handleEventError(Object error, StackTrace trace) {
  if (!(EventOrder.uncaught?.call(error, trace) ?? false)) {
    Error.throwWithStackTrace(error, trace);
  }
}

/// Lets each source end what it has, such as native finalizers.
void _endEvents() {
  for (final source in _outside) {
    source.end();
  }
}

/// Handles what has happened outside, then the timers whose time has come.
/// Returns whether there was anything outside, or the isolate is paused.
bool _runOutside() {
  var isAny = false;
  for (var i = 0; i < _outside.length; i++) {
    // What happens meanwhile comes after the timers, and nothing but control
    // messages once a control message pauses the isolate.
    for (
      var rest = _outside[i].happened;
      rest > 0 && !EventOrder.isPaused;
      rest--
    ) {
      if (!_outside[i].runOne()) break;
      isAny = true;
      _idleSince = 0;
      _runImmediate();
    }
  }
  // A control message that paused it is something too.
  if (EventOrder.isPaused) return true;
  if (isAny) _EventTimer._runNext(waits: false);
  return isAny;
}

/// Handles messages to the control port while the isolate is paused, and waits
/// for them while anything else keeps it alive. Returns whether it goes on.
bool _runPaused() {
  final control = EventOrder.control!;
  control.happened;
  if (!EventOrder.isPaused) return true;
  final isAlive =
      !_EventTimer._isEmpty || _outside.any((source) => source.keepsAlive);
  if (isAlive) control.wait(-1);
  return isAlive;
}

/// Waits for something outside, if that has to be. Returns whether it did.
bool _waitOutside() {
  if (!_outside.any((source) => source.keepsAlive)) return false;
  _wait(-1);
  return true;
}

/// When the isolate began to wait with nothing to do, in nanoseconds, or 0.
var _idleSince = 0;

/// How long the isolate waits with nothing to do before it gives back the
/// memory blocks that wait to be reused, in microseconds.
const _idleRelease = 1000000;

/// Waits for something to happen, for [microseconds] at most unless that is
/// negative.
void _wait(int microseconds) {
  if (hasWaiting) {
    final now = steadyTime();
    if (_idleSince == 0) _idleSince = now;
    final left = _idleRelease - (now - _idleSince) ~/ 1000;
    if (left <= 0) {
      releaseWaiting();
    } else if (microseconds < 0 || microseconds > left) {
      microseconds = left;
    }
  }
  // Only one can be waited for, and others are asked again soon.
  const soon = 2000;
  if (_outside.isEmpty) return pause(microseconds);
  final source = _outside.lastWhere(
    (source) => source.keepsAlive,
    orElse: () => _outside.last,
  );
  final isLong = microseconds < 0 || microseconds > soon;
  source.wait(_outside.length > 1 && isLong ? soon : microseconds);
}

@patch
class Timer {
  @patch
  static Timer _createTimer(Duration duration, void callback()) =>
      _EventTimer(duration.inMilliseconds, (_) {
        callback();
      }, false);

  @patch
  static Timer _createPeriodicTimer(
    Duration duration,
    void callback(Timer timer),
  ) => _EventTimer(duration.inMilliseconds, callback, true);
}

/// Timers, in the order in which the official runtime runs them.
class _EventTimer implements Timer {
  /// Those that wait for no time, in the order in which they were made.
  static final List<_EventTimer> _immediate = [];

  /// Those that wait, the first ones first.
  static final List<_EventTimer> _waiting = [];
  static int _count = 0;

  void Function(Timer timer)? _callback;
  final int _milliseconds;
  final bool _repeats;
  int _wakeup;
  int _id;
  int _tick = 0;

  /// Where it is among messages, if it waits for no time.
  int _number = 0;

  _EventTimer(int milliseconds, this._callback, this._repeats)
    : _milliseconds = milliseconds < 0 ? 0 : milliseconds,
      _id = _count++,
      _wakeup = milliseconds <= 0 ? _now : _now + 1 + milliseconds {
    _enqueue();
  }

  static int get _now => steadyTime() ~/ 1000000;

  bool _isBefore(_EventTimer other) =>
      _wakeup < other._wakeup || _wakeup == other._wakeup && _id < other._id;

  void _enqueue() {
    if (_milliseconds == 0) {
      _number = EventOrder.take();
      _immediate.add(this);
      EventOrder.firstTimer = _firstNumber;
      return;
    }
    EventOrder.firstTimer = _firstNumber;
    EventOrder.placeDue = _placeDue;
    var at = _waiting.length;
    while (at > 0 && _isBefore(_waiting[at - 1])) {
      at--;
    }
    _waiting.insert(at, this);
  }

  /// Where the timers whose time has come are among messages, once that is
  /// found out, or else -1.
  static int _dueNumber = -1;

  /// Gives the timers whose time has come a number, if they have none.
  static void _placeDue() {
    if (_dueNumber < 0 &&
        _waiting.isNotEmpty &&
        _waiting.first._wakeup <= _now) {
      _dueNumber = EventOrder.next++;
    }
  }

  /// What [_firstNumber] gives when no timer is ready.
  static const _none = 0x7fffffffffffffff;

  static int _firstNumber() {
    final immediate = _immediate.isEmpty ? _none : _immediate.first._number;
    return _dueNumber >= 0 && _dueNumber < immediate ? _dueNumber : immediate;
  }

  static bool get _isEmpty => _immediate.isEmpty && _waiting.isEmpty;

  bool get isActive => _callback != null;

  int get tick => _tick;

  void cancel() {
    _callback = null;
    _waiting.remove(this);
  }

  /// Runs the timers that come next, or waits for the first one. Returns
  /// whether there were any.
  static bool _runNext({bool waits = true}) {
    _placeDue();
    final now = _now;
    final first = _firstNumber();
    if (first == _none) {
      if (_waiting.isEmpty) return false;
      // What happens outside comes first.
      final rest = _waiting.first._wakeup - now;
      if (waits) _wait(rest > 1000 ? 1000000 : rest * 1000);
      return true;
    }
    // Messages that came before are handled first.
    if (EventOrder.firstMessage() < first) return true;
    final pending = <_EventTimer>[];
    if (first == _dueNumber) {
      // Those that were due can be canceled since, and those after the first
      // immediate one wait for it.
      _dueNumber = -1;
      final immediate = _immediate.firstOrNull;
      while (_waiting.isNotEmpty &&
          (immediate == null
              ? _waiting.first._wakeup <= now
              : _waiting.first._isBefore(immediate))) {
        pending.add(_waiting.removeAt(0));
      }
    } else {
      // Those due that come first are handled with it.
      final immediate = _immediate.removeAt(0);
      while (_waiting.isNotEmpty && _waiting.first._isBefore(immediate)) {
        pending.add(_waiting.removeAt(0));
      }
      pending.add(immediate);
    }
    var i = 0;
    _idleSince = 0;
    try {
      for (; i < pending.length; i++) {
        pending[i]._run();
      }
    } finally {
      // Those after one that threw come again.
      for (i++; i < pending.length; i++) {
        pending[i]._enqueue();
      }
    }
    return true;
  }

  void _run() {
    final callback = _callback;
    // Timers that ran before can cancel this one.
    if (callback == null) return;
    if (!_repeats) {
      _callback = null;
    } else if (_milliseconds > 0) {
      final missed = (_now - _wakeup) ~/ _milliseconds;
      if (missed > 0 && _now - _wakeup > _milliseconds) {
        _wakeup += missed * _milliseconds;
        _tick += missed;
      }
    }
    _tick++;
    try {
      callback(this);
    } finally {
      // It comes again also after an error that does not end the isolate.
      if (_repeats && _callback != null) {
        _id = _count++;
        _wakeup = _milliseconds > 0 ? _wakeup + _milliseconds : _now;
        _enqueue();
      }
    }
    _runImmediate();
  }
}
