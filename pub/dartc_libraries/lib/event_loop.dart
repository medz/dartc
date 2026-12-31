/// Runs what a program scheduled: first every task, then what time or the
/// system makes ready, with every task it causes before the next.
library;

import 'dart:math' show max;

import 'package:dartc_libraries/primitives.dart';
import 'package:dartc_libraries/system/system.dart';

/// Work that waits in a queue. An object that is its own task needs no
/// allocation to wait.
abstract class Task() {
  /// The task after this one in the queue that holds it.
  Task? next;

  void run();
}

/// What makes an `async` body go on after a wait, which knows who waits for it.
abstract interface class ResumedBody() {
  /// For each body that waits for this one, where that goes on and the line at
  /// which it stopped.
  List<int> callers();
}

/// Set while a body goes on like that, in a program that records traces.
ResumedBody? resumedBody;

Task? _first;
Task? _last;

/// Whether a task waits.
bool get hasTasks => _first != null;

/// Runs [task] after the tasks that wait already.
void schedule(Task task) {
  final last = _last;
  last == null ? _first = task : last.next = task;
  _last = task;
}

/// Runs [task] before the tasks that wait already.
void scheduleFirst(Task task) {
  task.next = _first;
  _first = task;
  _last ??= task;
}

/// The word of what an isolate has for itself that is one once it has to end at
/// once. Before, it is the address of code or zero.
const interruption = 24;

/// Whether another isolate has asked for the end of this one.
bool get isInterrupted =>
    interrupts() && loadShared(currentIsolate() + interruption) == 1;

/// Handles what others ask of the isolate, for which it does not wait for the
/// next event. Null if nobody can.
void Function()? afterEvent;

/// Runs the tasks that wait and those they schedule. That ends an event.
void runTasks() {
  for (var task = _first; task != null; task = _first) {
    final next = task.next;
    _first = next;
    if (next == null) _last = null;
    task
      ..next = null
      ..run();
    // Such tasks can go on for ever.
    if (isInterrupted) break;
  }
  afterEvent?.call();
}

/// Something to do at a time of [monotonicNanoseconds].
///
/// Those that are set form a tree in which none goes off before the one above
/// it: a pairing heap. To set one takes one comparison, and to cancel one with
/// none below it takes none. The next one costs the logarithm of their number
/// over a run of many.
abstract class Alarm() {
  // The three links come first, where a message between isolates drops them.

  /// The first alarm below this one.
  Alarm? _below;

  /// The next alarm below the same one.
  Alarm? _next;

  /// The alarm whose [_next] or [_below] this is.
  Alarm? _previous;

  var _due = 0;

  /// Tells apart alarms for the same time, which go off in the order of their
  /// setting.
  var _order = 0;

  bool get isSet => _previous != null || identical(this, _nextAlarm);

  void ring();

  void set(int due) {
    _due = due;
    _order = _set++;
    final next = _nextAlarm;
    _nextAlarm = next == null ? this : _join(next, this);
  }

  void cancel() {
    if (!isSet) return;
    final below = _joinAll(_below);
    _below = null;
    final previous = _previous;
    if (previous == null) {
      _nextAlarm = below;
      return;
    }
    final next = _next;
    identical(previous._below, this)
        ? previous._below = next
        : previous._next = next;
    next?._previous = previous;
    _next = _previous = null;
    if (below != null) _nextAlarm!._putBelow(below);
  }

  bool _isBefore(Alarm other) =>
      _due < other._due || _due == other._due && _order < other._order;

  /// Puts [alarm] below this one, which it gives.
  Alarm _putBelow(Alarm alarm) {
    final next = _below;
    next?._previous = alarm;
    _below = alarm
      .._next = next
      .._previous = this;
    return this;
  }
}

var _set = 0;

/// The alarm that goes off first, with all others below it.
Alarm? _nextAlarm;

/// Puts the later of two alarms below the other, which it gives.
Alarm _join(Alarm a, Alarm b) =>
    b._isBefore(a) ? b._putBelow(a) : a._putBelow(b);

/// Joins [first] and those next to it: by twos, and then the last pair with
/// each before it. That halves the alarms next to each other for later calls.
Alarm? _joinAll(Alarm? first) {
  Alarm? pairs;
  for (var alarm = first; alarm != null;) {
    final other = alarm._next;
    final rest = other?._next;
    final pair = other == null ? alarm : _join(alarm, other);
    pairs = pair.._next = pairs;
    alarm = rest;
  }
  if (pairs == null) return null;
  var joined = pairs;
  for (var pair = pairs._next; pair != null;) {
    final rest = pair._next;
    joined = _join(joined, pair);
    pair = rest;
  }
  return joined
    .._next = null
    .._previous = null;
}

/// Waits for descriptors, processes, signals or other isolates.
@pragma('vm:isolate-unsendable')
abstract class EventSource() {
  var _awaited = 0;

  /// Whether something can still happen, so that the program must wait.
  bool get isActive => _awaited > 0;

  /// Counts one more thing that the program waits for.
  void begin() => _awaited++;
  void end() => _awaited--;

  /// Handles what is ready. Waits until something is, but no longer than
  /// [nanoseconds] if it is not negative.
  void poll(int nanoseconds);
}

/// The one source of a program that waits for more than time.
EventSource? eventSource;

/// Handles the objects that the collector found dead. Null if the program has
/// no finalizer.
void Function()? afterCollection;

var _collections = 0;

void _noticeCollections() {
  final handle = afterCollection;
  if (handle == null) return;
  final count = collections();
  if (count == _collections) return;
  _collections = count;
  handle();
}

/// Gets each error that nothing handled, and decides whether the isolate goes on
/// after it. Null if the program ends with the first.
bool Function(Object error, StackTrace trace)? onUncaughtError;

/// What the program ends with once nothing is left to do. The last isolate to
/// set it decides.
int get exitStatus => loadInt64(sharedWord());
set exitStatus(int status) => store64(sharedWord(), status);

/// Runs until nothing is left to do, and gives [exitStatus].
int runEventLoop() {
  runTasks();
  var hasLooked = false;
  while (true) {
    if (!isLibrary || _nextAlarm != null) _ring();
    _noticeCollections();
    final source = eventSource;
    final wait = switch (_nextAlarm) {
      final alarm? => max(0, alarm._due - monotonicNanoseconds()),
      null when source != null && source.isActive => -1,
      null => null,
    };
    if (wait == null) {
      if (!isLibrary || source == null || hasLooked) return exitStatus;
      // Nothing waits for some ports of a library, which hear of what has come
      // when C calls it again.
      hasLooked = true;
      source.poll(0);
      runTasks();
      continue;
    }
    if (source != null) {
      // One that nothing here waits for can still bring commands.
      source.poll(wait);
      runTasks();
    } else if (wait > 0) {
      sleep(wait);
    }
  }
}

/// Rings the alarms that are due by now, but none that they set.
void _ring() {
  final now = monotonicNanoseconds();
  final set = _set;
  for (
    var alarm = _nextAlarm;
    alarm != null && alarm._due <= now && alarm._order < set;
    alarm = _nextAlarm
  ) {
    alarm
      ..cancel()
      ..ring();
    runTasks();
  }
}
