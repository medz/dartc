# A timed function without a tool

[`Timeline.timeSync`](../../src/sdk/std/lib/developer/timeline.dart#L174-L176)
calls a function between two events. No tool can attach to these programs, so
nothing is recorded, and the C only calls through a pointer.

The function counts its calls and gives the number of the call (`value`), or
throws it for the caller to catch (`throw`). The sum for n calls is
n(n + 1)/2. An error in the C is an object in the memory of a round.

## Program and expected output

```dart program.dart
// Arguments: value 200000000
// Arguments: throw 5000000

import 'dart:developer';

var _calls = 0;

int next() => ++_calls;

int fail() => throw Failure(++_calls);

final class Failure(final int call);

void main(List<String> args) {
  final n = int.parse(args[1]);
  final work = args[0] == 'value' ? next : fail;
  var total = 0;
  for (var i = 0; i < n; i++) {
    try {
      total += Timeline.timeSync('work', work);
    } on Failure catch (failure) {
      total += failure.call;
    }
  }
  print(total);
}
```

```text stdout.value
20000000100000000
```

```text stdout.throw
12500002500000
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t run(Heap *, int64_t, bool);
int main(int argc, char **argv) {
  Heap heap = reserve();
  printf("%lld\n", (long long)run(&heap, input(argv[2]), argv[1][0] == 't'));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
typedef struct Failure { int64_t call; } Failure;
typedef struct Result { int64_t value; Failure *thrown; } Result;
static int64_t calls;
static Result next(Heap *heap) { return (Result){++calls, NULL}; }
static Result fail(Heap *heap) {
  Failure *failure = take(heap, sizeof(Failure));
  failure->call = ++calls;
  return (Result){0, failure};
}
static int64_t attempt(Heap heap, Result (*work)(Heap *)) {
  Result result = work(&heap);
  return result.thrown ? result.thrown->call : result.value;
}
int64_t run(Heap *heap, int64_t n, bool fails) {
  Result (*work)(Heap *) = fails ? fail : next;
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++) total += attempt(*heap, work);
  return total;
}
```
