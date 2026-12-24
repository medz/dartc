# Microtasks, timers and errors of a zone

[Microtasks run in the order in which they were
scheduled](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/async/schedule_microtask.dart#L120-L124), before any
timer. One program schedules a thousand and then a timer for the next turn
(`microtask`). Another has a thousand timers without delay in each turn
(`timer`), and one creates as many for the next hour and [cancels
them](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/async/timer.dart#L110-L123) (`cancel`). The last throws
in each of a thousand microtasks of a zone, whose handler gets the errors
(`error`).

Each microtask, timer and error adds its number below 1,000, which gives
499,500 for each turn. Canceled timers never run, and the turn adds one.

The C has the microtasks in [a queue](tasks.h) and the timers in a heap by
their time, which it reads from the clock, and then by their number. Both take
structures from `malloc`. Nothing sleeps, since a timer is due when all else is
done.

## Native measurements

At [15e37814d](https://github.com/medz/dartc/commit/15e37814d) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `microtask 5000` | 172 M | 254 M | 0.68 | 48 ms | 47 ms | 1.02 |
| `timer 2000` | 258 M | 551 M | 0.47 | 88 ms | 114 ms | 0.77 |
| `cancel 5000` | 624 M | 1013 M | 0.62 | 216 ms | 196 ms | 1.10 |
| `error 2000` | 360 M | 246 M | 1.47 | 98 ms | 35 ms | 2.84 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.8 / 1.3 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 34,264 / 2,548 | 33,184 / 2,604 | 35,104 / 2,539 |
| File | 82,537 / 34,624 | 50,744 / 71,816 | 52,088 / 17,032 |

dartc keeps the timers in a [pairing heap](../../pub/dartc_libraries/lib/event_loop.dart),
a tree that they form by themselves: one comparison sets a timer, and none
cancels one with no other below it. The same tree in C needs 364 M cycles for
`timer` and 701 M for `cancel`, 1.4 and 1.0 times those of dartc. On
Linux an object made beside each read of the clock adds 4.4 ns, on macOS 1.2,
which is part of what `cancel` needs more there. Neither side enters the kernel for a timer that is due.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `microtask 5000` | 258 M | 259 M | 1.00 | 47.8 ms | 47.6 ms | 1.00 |
| `timer 2000` | 545 M | 445 M | 0.82 | 116 ms | 109 ms | 0.94 |
| `cancel 5000` | 1019 M | 748 M | 0.73 | 201 ms | 179 ms | 0.89 |
| `error 2000` | 251 M | 248 M | 0.99 | 34.5 ms | 34.9 ms | 1.01 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 2,548 / 2,496 | 2,604 / 2,520 | 2,539 / 2,490 |
| File | 34,616 / 34,632 | 71,824 / 71,856 | 17,040 / 17,040 |

The assembly replaces the search for a place in the heap of timers, the only
loop of the C with more than a call in it. It compares time and number as one of
128 bits, so equal times cost no branch. `microtask` and `error` do not use it:
they are the queue and the allocator.

The C of this table keeps the functions apart that the assembly replaces.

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
/* Moves `timer` down from `place` until no timer below runs before it. */
HOT void sink(Timer **timers, int64_t count, Timer *timer, int64_t place) {
  for (;;) {
    int64_t child = 2 * place + 1;
    if (child >= count) break;
    if (child + 1 < count && before(timers[child + 1], timers[child])) child++;
    if (!before(timers[child], timer)) break;
    timers[place] = timers[child];
    timers[place]->place = place;
    place = child;
  }
  timers[place] = timer;
  timer->place = place;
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
    sink(timers, timer_count, last, timer->place);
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

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
/* x0 and x1 are the timers and their count, x2 is one with x4 and x5 as its
   time and number, and x3 is its place. The two are compared as one number of
   128 bits. x9, x11 and x12 are the child that runs first, x6 is its place. */
.globl NAME(sink)
NAME(sink):
  ldp x4, x5, [x2]
1:
  lsl x6, x3, #1
  add x7, x6, #2
  add x6, x6, #1
  cmp x7, x1
  b.ge 3f
  add x8, x0, x6, lsl #3
  ldp x9, x10, [x8]
  ldp x11, x12, [x9]
  ldp x13, x14, [x10]
  cmp x14, x12
  sbcs xzr, x13, x11
  b.ge 2f
  mov x9, x10
  mov x11, x13
  mov x12, x14
  add x6, x6, #1
2:
  cmp x12, x5
  sbcs xzr, x11, x4
  b.ge 4f
  str x9, [x0, x3, lsl #3]
  str x3, [x9, #16]
  mov x3, x6
  b 1b
3:
  cmp x6, x1
  b.ge 4f
  ldr x9, [x0, x6, lsl #3]
  ldp x11, x12, [x9]
  b 2b
4:
  str x2, [x0, x3, lsl #3]
  str x3, [x2, #16]
  ret
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
/* rdi and rsi are the timers and their count, rdx is one with rbx and rbp as
   its time and number, and rcx is its place. The two are compared as one number
   of 128 bits. r8, r10 and r11 are the child that runs first, rax is its
   place. */
.globl NAME(sink)
NAME(sink):
  push %rbx
  push %rbp
  push %r12
  push %r13
  mov (%rdx), %rbx
  mov 8(%rdx), %rbp
.p2align 4
1:
  lea 2(%rcx,%rcx), %r9
  lea -1(%r9), %rax
  cmp %rsi, %r9
  jge 3f
  mov (%rdi,%rax,8), %r8
  mov (%rdi,%r9,8), %r12
  mov (%r8), %r10
  mov 8(%r8), %r11
  mov 8(%r12), %r13
  cmp %r11, %r13
  mov (%r12), %r13
  sbb %r10, %r13
  jge 2f
  mov %r9, %rax
  mov %r12, %r8
  mov (%r12), %r10
  mov 8(%r12), %r11
2:
  cmp %rbp, %r11
  sbb %rbx, %r10
  jge 4f
  mov %r8, (%rdi,%rcx,8)
  mov %rcx, 16(%r8)
  mov %rax, %rcx
  jmp 1b
3:
  cmp %rsi, %rax
  jge 4f
  mov (%rdi,%rax,8), %r8
  mov (%r8), %r10
  mov 8(%r8), %r11
  jmp 2b
4:
  mov %rdx, (%rdi,%rcx,8)
  mov %rcx, 16(%rdx)
  pop %r13
  pop %r12
  pop %rbp
  pop %rbx
  ret
```
