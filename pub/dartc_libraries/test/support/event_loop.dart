/// The operations of lib/event_loop.dart on the events of the Dart VM, for the
/// libraries above dart:async.
library;

import 'dart:async';
import 'dart:io' as io;

abstract class Task() {
  void run();
}

/// Only a program that dartc builds records who waits for a body.
abstract interface class ResumedBody() {
  List<int> callers();
}

ResumedBody? resumedBody;

/// The VM does not tell, so a task never goes on in place of the next.
bool get hasTasks => true;

void schedule(Task task) => scheduleMicrotask(task.run);

/// The microtasks run once the VM gets its turn.
void runTasks() {}

abstract class Alarm() {
  Timer? _timer;

  bool get isSet => _timer != null;

  void ring();

  /// The libraries above only set alarms that are due.
  void set(int due) => _timer = Timer(Duration.zero, () {
    _timer = null;
    ring();
  });

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }
}

abstract class EventSource() {
  var _awaited = 0;
  Timer? _timer;

  bool get isActive => _awaited > 0;

  void begin() {
    _awaited++;
    _timer ??= .periodic(const Duration(milliseconds: 1), (timer) {
      if (isActive) return poll(0);
      timer.cancel();
      _timer = null;
    });
  }

  void end() => _awaited--;

  void poll(int nanoseconds);
}

EventSource? eventSource;
void Function()? afterCollection;

int get exitStatus => io.exitCode;
set exitStatus(int status) => io.exitCode = status;
