/// Timers for the same time run in the order of their creation, those for
/// earlier times before them, and canceled ones never.
library;

import 'dart:async';
import 'dart:math';

void main() {
  final random = Random(7);
  final timers = <Timer>[], delays = <int>[], canceled = <int>{}, ran = <int>[];
  void cancel(int i) {
    if (timers[i].isActive) canceled.add(i);
    timers[i].cancel();
    if (timers[i].isActive) print('$i is still active');
  }

  for (var i = 0; i < 300; i++) {
    final delay = random.nextInt(3) * 40;
    delays.add(delay);
    timers.add(
      Timer(Duration(milliseconds: delay), () {
        ran.add(i);
        if (i % 7 == 0) cancel(random.nextInt(300));
      }),
    );
    if (i % 3 == 0) cancel(random.nextInt(i + 1));
  }
  print(timers.where((t) => t.isActive).length == 300 - canceled.length);
  Timer(const Duration(milliseconds: 160), () {
    final expected = [
      for (final delay in [0, 40, 80])
        for (var i = 0; i < 300; i++)
          if (delays[i] == delay && !canceled.contains(i)) i,
    ];
    print('$ran' == '$expected');
    print(timers.any((t) => t.isActive));
  });
}
