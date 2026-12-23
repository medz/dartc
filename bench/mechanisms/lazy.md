# Generators that are not finished

[Obtaining an iterable runs nothing of a `sync*`
function](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12780-L12782). The programs only obtain n of them (`never`),
take one value of each (`first`) or three (`part`), and then drop them. The
last 16 iterables stay reachable. [A loop over a whole one](generator.md) is
measured alone.

A generator starts at i and yields i, i + 1 and so on, after it counted that it
started. The sums are 0, n(n - 1)/2 and 3n(n - 1)/2 + 3n, with one more for
each that started.

The C has an iterable and its position in structures from `malloc` and gives
them back when they are replaced.

## Native measurements

At [afe8340f9](https://github.com/medz/dartc/commit/afe8340f9) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `never 50000000` | 632 M | 2398 M | 0.26 | 79.5 ms | 327 ms | 0.24 |
| `first 20000000` | 423 M | 1027 M | 0.41 | 103 ms | 145 ms | 0.71 |
| `part 20000000` | 694 M | 1268 M | 0.55 | 216 ms | 222 ms | 0.98 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.2 / 1.5 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 21,696 / 768 | 23,024 / 896 | 24,080 / 775 |
| File | 66,057 / 34,000 | 37,008 / 70,888 | 37,536 / 16,312 |

An iterator that nobody advances is only an allocation, and the C has the same
state with an indirect call.

## Program and expected output

```dart program.dart
// Arguments: never 50000000
// Arguments: first 20000000
// Arguments: part 20000000

var started = 0;

Iterable<int> numbers(int start) sync* {
  started++;
  for (var i = start; ; i++) {
    yield i;
  }
}

void main(List<String> args) {
  final n = int.parse(args[1]);
  final count = switch (args[0]) {
    'never' => 0,
    'first' => 1,
    _ => 3,
  };
  final kept = List<Iterable<int>>.filled(16, const []);
  var total = 0;
  for (var i = 0; i < n; i++) {
    final values = kept[i & 15] = numbers(i);
    if (count == 0) continue;
    final iterator = values.iterator;
    for (var k = 0; k < count && iterator.moveNext(); k++) {
      total += iterator.current;
    }
  }
  print(total + started);
}
```

```text stdout.never
0
```

```text stdout.first
200000010000000
```

```text stdout.part
600000050000000
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t run(int64_t, int64_t);
int main(int argc, char **argv) {
  int64_t count = argv[1][0] == 'n' ? 0 : argv[1][0] == 'f' ? 1 : 3;
  printf("%lld\n", (long long)run(input(argv[2]), count));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <stdlib.h>
static int64_t started;
typedef struct Iterator {
  bool (*next)(struct Iterator *);
  enum { START, YIELDED } state;
  int64_t i;
} Iterator;
typedef struct Iterable {
  bool (*next)(Iterator *);
  int64_t start;
} Iterable;
static bool next_number(Iterator *it) {
  if (it->state == YIELDED) {
    it->i++;
  } else {
    started++;
    it->state = YIELDED;
  }
  return true;
}
static void *allocate(size_t bytes) {
  void *memory = malloc(bytes);
  if (!memory) exhausted();
  return memory;
}
int64_t run(int64_t n, int64_t count) {
  Iterable *kept[16] = {0};
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++) {
    Iterable *values = allocate(sizeof(Iterable));
    *values = (Iterable){next_number, i};
    free(kept[i & 15]);
    kept[i & 15] = values;
    if (count == 0) continue;
    Iterator it = {values->next, START, values->start};
    for (int64_t k = 0; k < count && it.next(&it); k++) total += it.i;
  }
  for (int i = 0; i < 16; i++) free(kept[i]);
  return total + started;
}
```
