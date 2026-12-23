# Functions that await

A loop awaits one call after the other. [Each await suspends its
function](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16855-L16930), also when the value is no future
(`value`). A future that a completer completes after the call (`pending`) is
awaited in the same way. A function that throws after its first await
(`error`) runs its `finally` and gives the error to the `catch` of the loop.

The calls get 0 to n - 1 and give one more or throw their number. The sums are
n(n + 1)/2, and n(n - 1)/2 with one more for each `finally`.

A suspended function in the C is a structure from `malloc` that ends with the
function. What goes on is put in [a queue](tasks.h), once for the awaited value
and once for the result.

## Native measurements

At [afe8340f9](https://github.com/medz/dartc/commit/afe8340f9) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `value 5000000` | 509 M | 487 M | 1.05 | 150 ms | 65.5 ms | 2.29 |
| `pending 5000000` | 578 M | 974 M | 0.59 | 167 ms | 94.2 ms | 1.77 |
| `error 2000000` | 681 M | 316 M | 2.16 | 189 ms | 37.7 ms | 5.01 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.2 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 40,508 / 1,528 | 38,976 / 2,248 | 39,808 / 2,530 |
| File | 82,537 / 34,128 | 59,296 / 71,128 | 59,544 / 16,504 |

An error travels through a throw, a handler and a completion for each function.
The C passes a tag along the same queue.

## Program and expected output

```dart program.dart
// Arguments: value 5000000
// Arguments: pending 5000000
// Arguments: error 2000000

import 'dart:async';

var closed = 0;

Future<int> value(int i) async => await i + 1;

Future<int> pending(Future<int> before) async => await before + 1;

final class Failure(final int number);

Future<int> error(int i) async {
  try {
    if (await i >= 0) throw Failure(i);
    return 0;
  } finally {
    closed++;
  }
}

Future<void> main(List<String> args) async {
  final kind = args[0], n = int.parse(args[1]);
  var total = 0;
  for (var i = 0; i < n; i++) {
    if (kind == 'value') {
      total += await value(i);
    } else if (kind == 'pending') {
      final completer = Completer<int>();
      final result = pending(completer.future);
      completer.complete(i);
      total += await result;
    } else {
      try {
        total += await error(i);
      } on Failure catch (failure) {
        total += failure.number;
      }
    }
  }
  print(total + closed);
}
```

```text stdout.value
12500002500000
```

```text stdout.pending
12500002500000
```

```text stdout.error
2000001000000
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
typedef struct Failure { int64_t number; } Failure;
typedef struct Future {
  bool done;
  int64_t value;
  Failure *error;
  Task *listener;
} Future;
static void await(Future *future, Task *task) {
  if (future->done) enqueue(task);
  else future->listener = task;
}
static void complete(Future *future, int64_t value, Failure *error) {
  *future = (Future){true, value, error, future->listener};
  if (future->listener) enqueue(future->listener);
}
/* A suspended call. It waits for `own` or for a future of the caller. */
typedef struct Call {
  Task task;
  Future own, result, *awaited;
} Call;
static Call *call(void (*run)(Task *), Future *awaited, int64_t value) {
  Call *call = allocate(sizeof(Call));
  *call = (Call){.task = {run}, .own = {true, value, NULL, NULL}};
  call->awaited = awaited ? awaited : &call->own;
  await(call->awaited, &call->task);
  return call;
}
static void increment(Task *task) {
  Call *call = (Call *)task;
  complete(&call->result, call->awaited->value + 1, NULL);
}
static int64_t closed;
static void fail(Task *task) {
  Call *call = (Call *)task;
  int64_t number = call->awaited->value;
  Failure *failure = NULL;
  if (number >= 0) {
    failure = allocate(sizeof(Failure));
    failure->number = number;
  }
  closed++;
  complete(&call->result, 0, failure);
}
typedef struct Loop {
  Task task;
  int64_t i, n, total;
  char kind;
  Call *call;
  Future *completer;
} Loop;
static void next(Task *task) {
  Loop *loop = (Loop *)task;
  if (loop->call) {
    Future result = loop->call->result;
    loop->total += result.error ? result.error->number : result.value;
    free(result.error);
    free(loop->call);
    free(loop->completer);
    loop->i++;
  }
  if (loop->i == loop->n) return;
  loop->completer = NULL;
  if (loop->kind == 'v') {
    loop->call = call(increment, NULL, loop->i);
  } else if (loop->kind == 'p') {
    loop->completer = allocate(sizeof(Future));
    *loop->completer = (Future){0};
    loop->call = call(increment, loop->completer, 0);
    complete(loop->completer, loop->i, NULL);
  } else {
    loop->call = call(fail, NULL, loop->i);
  }
  await(&loop->call->result, &loop->task);
}
int64_t run(int64_t n, char kind) {
  Loop loop = {.task = {next}, .n = n, .kind = kind};
  next(&loop.task);
  drain();
  return loop.total + closed;
}
```
