# Microtasks, timers and errors of a zone

[Microtasks run in the order in which they were
scheduled](../../std/lib/async/schedule_microtask.dart#L120-L124), before any
timer. One program schedules a thousand and then a timer for the next turn
(`microtask`). Another has a thousand timers without delay in each turn
(`timer`), and one creates as many for the next hour and [cancels
them](../../std/lib/async/timer.dart#L110-L123) (`cancel`). The last throws
in each of a thousand microtasks of a zone, whose handler gets the errors
(`error`).

Each microtask, timer and error adds its number below 1,000, which gives
499,500 for each turn. Canceled timers never run, and the turn adds one.

The C has the microtasks in [a queue](tasks.h) and the timers in a heap by
their time, which it reads from the clock, and then by their number. Both take
structures from `malloc`. Nothing sleeps, since a timer is due when all else is
done.

## Native measurements

At [afe8340f9](https://github.com/medz/dartc/commit/afe8340f9) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `microtask 5000` | 142 M | 255 M | 0.56 | 36.8 ms | 47.3 ms | 0.78 |
| `timer 2000` | 750 M | 543 M | 1.38 | 519 ms | 116 ms | 4.47 |
| `cancel 5000` | 1939 M | 1016 M | 1.91 | 1347 ms | 205 ms | 6.58 |
| `error 2000` | 341 M | 246 M | 1.38 | 96.0 ms | 34.8 ms | 2.75 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 3.0 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 34,276 / 2,396 | 32,688 / 2,440 | 33,664 / 2,351 |
| File | 82,537 / 34,608 | 51,616 / 71,816 | 51,944 / 17,032 |

On Linux each timer reads the clock by a call of the kernel. The kernel takes half
of the processor time of `timer` and `cancel`. The C library reads the clock from
a page that the kernel maps for this.

## Program and expected output

```dart program.dart
// Arguments: microtask 5000
// Arguments: timer 2000
// Arguments: cancel 5000
// Arguments: error 2000

import 'dart:async';

final class Failure(final int number);

var total = 0;

void turn(String kind, int left) {
  if (left == 0) {
    print(total);
    return;
  }
  switch (kind) {
    case 'microtask':
      for (var i = 0; i < 1000; i++) {
        scheduleMicrotask(() => total += i);
      }
    case 'timer':
      for (var i = 0; i < 1000; i++) {
        Timer.run(() => total += i);
      }
    case 'cancel':
      final timers = [
        for (var i = 0; i < 1000; i++)
          Timer(const Duration(hours: 1), () => total += i),
      ];
      for (final timer in timers) {
        timer.cancel();
      }
      total++;
    default:
      runZonedGuarded(() {
        for (var i = 0; i < 1000; i++) {
          scheduleMicrotask(() => throw Failure(i));
        }
      }, (error, _) => total += (error as Failure).number);
  }
  Timer.run(() => turn(kind, left - 1));
}

void main(List<String> args) => turn(args[0], int.parse(args[1]));
```

```text stdout.microtask
2497500000
```

```text stdout.timer
999000000
```

```text stdout.cancel
5000
```

```text stdout.error
999000000
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t run(int64_t, char);
int main(int argc, char **argv) {
  printf("%lld\n", (long long)run(input(argv[2]), argv[1][0]));
  return 0;
}
```

## C

```c kernel.c
#include "tasks.h"
#include <time.h>
typedef struct Timer {
  int64_t due, number, place; /* No place once it ran or was canceled. */
  void (*run)(struct Timer *);
  int64_t value;
} Timer;
static Timer **timers;
static int64_t timer_count, timer_capacity, timer_number;
static bool before(const Timer *a, const Timer *b) {
  return a->due != b->due ? a->due < b->due : a->number < b->number;
}
static void put(Timer *timer, int64_t place) {
  timers[place] = timer;
  timer->place = place;
}
static void rise(Timer *timer, int64_t place) {
  while (place > 0 && before(timer, timers[(place - 1) / 2])) {
    put(timers[(place - 1) / 2], place);
    place = (place - 1) / 2;
  }
  put(timer, place);
}
static void sink(Timer *timer, int64_t place) {
  for (;;) {
    int64_t child = 2 * place + 1;
    if (child >= timer_count) break;
    if (child + 1 < timer_count && before(timers[child + 1], timers[child]))
      child++;
    if (!before(timers[child], timer)) break;
    put(timers[child], place);
    place = child;
  }
  put(timer, place);
}
static int64_t now(void) {
  struct timespec time;
  clock_gettime(CLOCK_MONOTONIC, &time);
  return time.tv_sec * 1000000000 + time.tv_nsec;
}
static Timer *start(int64_t delay, void (*run)(Timer *), int64_t value) {
  if (timer_count == timer_capacity) {
    timer_capacity = timer_capacity ? 2 * timer_capacity : 16;
    timers = realloc(timers, timer_capacity * sizeof(Timer *));
    if (!timers) exhausted();
  }
  Timer *timer = allocate(sizeof(Timer));
  *timer = (Timer){now() + delay, timer_number++, 0, run, value};
  rise(timer, timer_count++);
  return timer;
}
static void cancel(Timer *timer) {
  Timer *last = timers[--timer_count];
  if (last != timer) {
    sink(last, timer->place);
    rise(last, last->place);
  }
  timer->place = -1;
}
static int64_t total;
typedef struct Add { Task task; int64_t value; } Add;
static void add(Task *task) {
  total += ((Add *)task)->value;
  free(task);
}
typedef struct Zone { void (*handle)(int64_t); } Zone;
typedef struct Failure { int64_t number; } Failure;
typedef struct Guarded {
  Task task;
  const Zone *zone;
  Failure *(*body)(int64_t);
  int64_t value;
} Guarded;
static Failure *fail(int64_t value) {
  Failure *failure = allocate(sizeof(Failure));
  failure->number = value;
  return failure;
}
static void handle(int64_t number) { total += number; }
static void guard(Task *task) {
  Guarded *guarded = (Guarded *)task;
  Failure *failure = guarded->body(guarded->value);
  if (failure) guarded->zone->handle(failure->number);
  free(failure);
  free(guarded);
}
static void on_timer(Timer *timer) { total += timer->value; }
static char kind;
static void turn(Timer *timer) {
  int64_t left = timer->value;
  static const Zone zone = {handle};
  if (left == 0) return;
  if (kind == 'm') {
    for (int64_t i = 0; i < 1000; i++) {
      Add *task = allocate(sizeof(Add));
      *task = (Add){{add}, i};
      enqueue(&task->task);
    }
  } else if (kind == 't') {
    for (int64_t i = 0; i < 1000; i++) start(0, on_timer, i);
  } else if (kind == 'c') {
    Timer *made[1000];
    for (int64_t i = 0; i < 1000; i++)
      made[i] = start((int64_t)3600 * 1000000000, on_timer, i);
    for (int64_t i = 0; i < 1000; i++) {
      cancel(made[i]);
      free(made[i]);
    }
    total++;
  } else {
    for (int64_t i = 0; i < 1000; i++) {
      Guarded *task = allocate(sizeof(Guarded));
      *task = (Guarded){{guard}, &zone, fail, i};
      enqueue(&task->task);
    }
  }
  start(0, turn, left - 1);
}
int64_t run(int64_t turns, char which) {
  kind = which;
  start(0, turn, turns);
  while (timer_count > 0) {
    Timer *timer = timers[0];
    while (timer->due > now()) {}
    cancel(timer);
    timer->run(timer);
    free(timer);
    drain();
  }
  return total;
}
```
