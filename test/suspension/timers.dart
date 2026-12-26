/// Timers for the same time run in the order of their creation, those for
/// earlier times before them, none before its time, and canceled ones never.
library;

import 'dart:async';
import 'dart:math';

void main() {
  final random = Random(7), clock = Stopwatch()..start();
  final timers = <Timer>[], delays = <int>[], canceled = <int>{}, ran = <int>[];
  // The microseconds between which each timer is due. The program can stop for
  // any time while it creates them, so only these tell which is due first.
  final earliest = <int>[], latest = <int>[];
  var isEarly = false;
  void cancel(int i) {
    if (timers[i].isActive) canceled.add(i);
    timers[i].cancel();
    if (timers[i].isActive) print('$i is still active');
  }

  /// Whether [i] has to run before [other].
  bool isAhead(int i, int other) =>
      i < other && delays[i] <= delays[other] || latest[i] < earliest[other];

  bool isInOrder() {
    for (final (at, i) in ran.indexed) {
      for (var before = 0; before < at; before++) {
        if (isAhead(i, ran[before])) return false;
      }
    }
    return true;
  }

  for (var i = 0; i < 300; i++) {
    final delay = random.nextInt(3) * 40;
    delays.add(delay);
    earliest.add(clock.elapsedMicroseconds + delay * 1000);
    timers.add(
      Timer(Duration(milliseconds: delay), () {
        if (clock.elapsedMicroseconds < earliest[i]) isEarly = true;
        ran.add(i);
        if (i % 7 == 0) cancel(random.nextInt(300));
      }),
    );
    latest.add(clock.elapsedMicroseconds + 1 + delay * 1000);
    if (i % 3 == 0) cancel(random.nextInt(i + 1));
  }
  print(timers.where((t) => t.isActive).length == 300 - canceled.length);
  Timer(const Duration(milliseconds: 160), () {
    print(ran.length == 300 - canceled.length && !ran.any(canceled.contains));
    print(isEarly);
    print(isInOrder());
    print(timers.any((t) => t.isActive));
  });
}
