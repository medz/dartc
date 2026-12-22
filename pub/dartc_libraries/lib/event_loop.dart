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

Task? _first;
Task? _last;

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

/// Runs the tasks that wait and those they schedule.
void runTasks() {
  for (var task = _first; task != null; task = _first) {
    final next = task.next;
    _first = next;
    if (next == null) _last = null;
    task
      ..next = null
      ..run();
  }
}

/// Something to do at a time of [monotonicNanoseconds].
abstract class Alarm() {
  var _due = 0;

  /// Tells apart alarms for the same time, which go off in the order of their
  /// setting.
  var _order = 0;

  /// The place in [_alarms], or -1.
  var _index = -1;

  bool get isSet => _index >= 0;

  void ring();

  void set(int due) {
    _due = due;
    _order = _set++;
    _index = _alarms.length;
    _alarms.add(this);
    _rise(this);
  }

  void cancel() {
    final index = _index;
    if (index < 0) return;
    _index = -1;
    final last = _alarms.removeLast();
    if (identical(last, this)) return;
    last._index = index;
    _alarms[index] = last;
    _rise(last);
    _sink(last);
  }

  bool _isBefore(Alarm other) =>
      _due < other._due || _due == other._due && _order < other._order;
}

var _set = 0;

/// A heap with the next alarm first.
final _alarms = <Alarm>[];

void _rise(Alarm alarm) {
  var index = alarm._index;
  while (index > 0) {
    final parent = _alarms[(index - 1) >> 1];
    if (!alarm._isBefore(parent)) break;
    final above = parent._index;
    _alarms[index] = parent.._index = index;
    index = above;
  }
  _alarms[index] = alarm.._index = index;
}

void _sink(Alarm alarm) {
  var index = alarm._index;
  while (true) {
    var below = 2 * index + 1;
    if (below >= _alarms.length) break;
    if (below + 1 < _alarms.length &&
        _alarms[below + 1]._isBefore(_alarms[below])) {
      below++;
    }
    final child = _alarms[below];
    if (!child._isBefore(alarm)) break;
    _alarms[index] = child.._index = index;
    index = below;
  }
  _alarms[index] = alarm.._index = index;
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
  while (true) {
    _ring();
    _noticeCollections();
    final source = eventSource;
    final wait = switch (_alarms.firstOrNull) {
      final alarm? => max(0, alarm._due - monotonicNanoseconds()),
      null when source != null && source.isActive => -1,
      null => null,
    };
    if (wait == null) return exitStatus;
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
  while (_alarms.isNotEmpty) {
    final alarm = _alarms.first;
    if (alarm._due > now || alarm._order >= set) return;
    alarm
      ..cancel()
      ..ring();
    runTasks();
  }
}
