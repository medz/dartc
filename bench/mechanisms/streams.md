# Asynchronous generators

An `async*` function yields numbers and counts in its `finally` how often it
was left. [A yield waits while the subscription is paused and ends the
function once it is canceled](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19615-L19700).

One loop adds up the numbers below n of a single stream (`steady`). Another
takes the first number of each of n streams (`first`), which cancels them and
[waits for the `finally`](../../std/lib/async/stream.dart#L2146-L2173).
A listener [pauses](../../std/lib/async/stream.dart#L2211-L2241) in
each event and goes on in a later microtask (`pause`). The sums are n(n - 1)/2
with one more for each stream that was left.

The C has the state of a stream and its subscription in one structure from
`malloc`. An event and the way back each go through [a queue](tasks.h).

## Native measurements

At [afe8340f9](https://github.com/medz/dartc/commit/afe8340f9) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `steady 5000000` | 543 M | 98.6 M | 5.50 | 151 ms | 33.2 ms | 4.53 |
| `first 2000000` | 502 M | 195 M | 2.57 | 142 ms | 33.0 ms | 4.29 |
| `pause 2000000` | 226 M | 62.9 M | 3.59 | 63.3 ms | 20.3 ms | 3.12 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.3 / 1.5 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 63,936 / 2,304 | 62,416 / 2,488 | 63,296 / 2,719 |
| File | 115,369 / 34,128 | 112,800 / 71,240 | 112,544 / 16,568 |

Each event completes a future, runs in its zone and passes several small calls.
The C resumes the consumer from the queue directly.

## Program and expected output

```dart program.dart
// Arguments: steady 5000000
// Arguments: first 2000000
// Arguments: pause 2000000

import 'dart:async';

var closed = 0;

Stream<int> numbers(int start) async* {
  try {
    for (var i = start; ; i++) {
      yield i;
    }
  } finally {
    closed++;
  }
}

Future<int> steady(int n) async {
  var total = 0;
  await for (final value in numbers(0)) {
    if (value == n) break;
    total += value;
  }
  return total;
}

Future<int> first(int n) async {
  var total = 0;
  for (var i = 0; i < n; i++) {
    await for (final value in numbers(i)) {
      total += value;
      break;
    }
  }
  return total;
}

Future<int> pause(int n) {
  final result = Completer<int>();
  var total = 0;
  late final StreamSubscription<int> subscription;
  void resume() => subscription.resume();
  subscription = numbers(0).listen((value) {
    if (value == n) {
      result.complete(subscription.cancel().then((_) => total));
      return;
    }
    total += value;
    subscription.pause();
    scheduleMicrotask(resume);
  });
  return result.future;
}

Future<void> main(List<String> args) async {
  final n = int.parse(args[1]);
  final total = await switch (args[0]) {
    'steady' => steady(n),
    'first' => first(n),
    _ => pause(n),
  };
  print(total + closed);
}
```

```text stdout.steady
12499997500001
```

```text stdout.first
2000001000000
```

```text stdout.pause
1999999000001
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
static int64_t closed;
/* A generator and its subscription. `body` goes on after a yield, `event`
   gives the number to the listener. */
typedef struct Stream {
  Task body, event;
  void (*listener)(struct Stream *, int64_t);
  Task *canceled; /* What waits for the end. */
  int64_t next;
  bool isPaused, isCanceled, isWaiting;
  void *owner;
} Stream;
#define FROM(type, member, task) \
  ((type *)((char *)(task) - offsetof(type, member)))
static void yield(Task *task) {
  Stream *stream = FROM(Stream, body, task);
  if (!stream->isCanceled) {
    enqueue(&stream->event);
    return;
  }
  closed++;
  enqueue(stream->canceled);
}
static void deliver(Task *task) {
  Stream *stream = FROM(Stream, event, task);
  stream->listener(stream, stream->next++);
  if (stream->isPaused) stream->isWaiting = true;
  else enqueue(&stream->body);
}
static void resume(Stream *stream) {
  stream->isPaused = false;
  if (!stream->isWaiting) return;
  stream->isWaiting = false;
  enqueue(&stream->body);
}
static Stream *listen(int64_t start, void (*listener)(Stream *, int64_t),
                      void *owner) {
  Stream *stream = allocate(sizeof(Stream));
  *stream = (Stream){{yield}, {deliver}, listener, NULL, start,
                     false, false, false, owner};
  enqueue(&stream->body);
  return stream;
}
static void cancel(Stream *stream, Task *then) {
  stream->isCanceled = true;
  stream->canceled = then;
}
typedef struct Loop {
  Task ended, resumed;
  int64_t i, n, total;
  char kind;
  Stream *stream;
} Loop;
static void on_number(Stream *stream, int64_t value) {
  Loop *loop = stream->owner;
  if (loop->kind == 'f') {
    loop->total += value;
    cancel(stream, &loop->ended);
  } else if (value == loop->n) {
    cancel(stream, &loop->ended);
  } else {
    loop->total += value;
    if (loop->kind != 'p') return;
    stream->isPaused = true;
    enqueue(&loop->resumed);
  }
}
static void on_resume(Task *task) { resume(FROM(Loop, resumed, task)->stream); }
static void on_end(Task *task) {
  Loop *loop = FROM(Loop, ended, task);
  free(loop->stream);
  if (loop->kind == 'f' && ++loop->i < loop->n)
    loop->stream = listen(loop->i, on_number, loop);
}
int64_t run(int64_t n, char kind) {
  Loop loop = {{on_end}, {on_resume}, 0, n, 0, kind, NULL};
  loop.stream = listen(0, on_number, &loop);
  drain();
  return loop.total + closed;
}
```
