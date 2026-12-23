# Errors, their text and their traces

A read of a list with ten elements at the indices 10 to 17 fails. The programs
catch [the error](../../std/lib/core/errors.dart#L241-L242) and add up
its value and its end (`value`), or ask for its text, which is free, and count
those that are not empty (`text`). Eight functions catch it and [throw it
again](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19093-L19130) before the last handler takes the value (`rethrow`).
[Its trace](../../std/lib/core/stacktrace.dart#L7-L13) from under 16
calls is only kept (`trace`), or its text asked for too (`render`). [Classes
of the program](exceptions.md) are thrown elsewhere.

The mean index is 13.5 and the end 9, which gives 22.5 for each read, and 13.5
where only the value counts. The rethrows add eight each, and the texts one.

An error in the C is a structure from `malloc`, given back by its handler, and
a function returns it beside its value. Only the programs that ask for a trace
record one. It holds the return addresses from the chain of frames, and its
text finds the function of each by a binary search in a table of the names.

## Native measurements

At [afe8340f9](https://github.com/medz/dartc/commit/afe8340f9) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `value 20000000` | 1564 M | 1415 M | 1.10 | 425 ms | 196 ms | 2.17 |
| `text 4000000` | 1301 M | 617 M | 2.11 | 310 ms | 84.0 ms | 3.69 |
| `rethrow 4000000` | 1382 M | 380 M | 3.63 | 396 ms | 63.6 ms | 6.23 |
| `trace 4000000` | 605 M | 797 M | 0.76 | 161 ms | 125 ms | 1.29 |
| `render 400000` | 206 M | 396 M | 0.52 | 54.3 ms | 79.8 ms | 0.68 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.2 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 20,892 / 2,424 | 22,224 / 3,248 | 23,200 / 2,614 |
| File | 66,057 / 50,848 | 36,240 / 72,232 | 36,664 / 17,256 |

A value that is only caught costs the construction and the search for its handler.
The C returns a code. `rethrow` searches twice, and the C has one more return.
Text is made only where the program asks for it.

## Program and expected output

```dart program.dart
// Arguments: value 20000000
// Arguments: text 4000000
// Arguments: rethrow 4000000
// Arguments: trace 4000000
// Arguments: render 400000

int read(List<int> list, int index) => list[index];

int pass(List<int> list, int index, int depth) {
  if (depth == 0) return read(list, index);
  try {
    return pass(list, index, depth - 1);
  } on RangeError {
    passed++;
    rethrow;
  }
}

int burrow(List<int> list, int index, int depth) =>
    depth == 0 ? read(list, index) : 1 + burrow(list, index, depth - 1);

var passed = 0;
StackTrace? kept;

void main(List<String> args) {
  final kind = args[0], n = int.parse(args[1]);
  final list = [for (var i = 0; i < 10; i++) i];
  var total = 0;
  for (var i = 0; i < n; i++) {
    final index = 10 + (i & 7);
    try {
      total += switch (kind) {
        'value' || 'text' => read(list, index),
        'rethrow' => pass(list, index, 8),
        _ => burrow(list, index, 16),
      };
    } on RangeError catch (error, trace) {
      switch (kind) {
        case 'value':
          total += (error.invalidValue as int) + (error.end as int);
        case 'text':
          if (error.toString().isNotEmpty) total++;
        case 'rethrow':
          total += error.invalidValue as int;
        case 'trace':
          kept = trace;
          total += error.invalidValue as int;
        default:
          if (trace.toString().isNotEmpty) total++;
      }
    }
  }
  print(total + passed);
}
```

```text stdout.value
450000000
```

```text stdout.text
4000000
```

```text stdout.rethrow
86000000
```

```text stdout.trace
54000000
```

```text stdout.render
400000
```

## Common native caller

```c caller.c
// Links: -fno-omit-frame-pointer
#include "caller.h"
enum { VALUE, TEXT, RETHROW, TRACE, RENDER };
extern int64_t run(int64_t, int, const int64_t *, int64_t);
int main(int argc, char **argv) {
  int64_t values[10];
  for (int i = 0; i < 10; i++) values[i] = i;
  /* Rethrow, render, trace and text begin alike. */
  int kind = argv[1][0] == 'v' ? VALUE : argv[1][2] == 'x' ? TEXT
      : argv[1][2] == 't' ? RETHROW : argv[1][2] == 'a' ? TRACE : RENDER;
  printf("%lld\n", (long long)run(input(argv[2]), kind, values, 10));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <stdlib.h>
#include <string.h>
enum { VALUE, TEXT, RETHROW, TRACE, RENDER };
enum { FRAMES = 32 };
typedef struct Trace { int count; void *addresses[FRAMES]; } Trace;
typedef struct Error { int64_t value, end; Trace *trace; } Error;
typedef struct List { int64_t length; const int64_t *values; } List;
typedef struct Result { int64_t value; Error *error; } Result;
static bool traced;
static void *allocate(size_t bytes) {
  void *memory = malloc(bytes);
  if (!memory) exhausted();
  return memory;
}
/* A frame begins with that of its caller and the return address. */
typedef struct Frame { struct Frame *caller; void *address; } Frame;
int64_t run(int64_t, int, const int64_t *, int64_t);
static __attribute__((noinline)) Trace *record(void *last) {
  Trace *trace = allocate(sizeof(Trace));
  Frame *frame = __builtin_frame_address(0);
  for (trace->count = 0; trace->count < FRAMES; frame = frame->caller) {
    trace->addresses[trace->count++] = frame->address;
    if (frame->caller == last) break;
  }
  return trace;
}
static void *last;
static __attribute__((noinline)) Error *range_error(int64_t value, int64_t end) {
  Error *error = allocate(sizeof(Error));
  *error = (Error){value, end, traced ? record(last) : NULL};
  return error;
}
static __attribute__((noinline)) Result get(const List *list, int64_t index) {
  if ((uint64_t)index >= (uint64_t)list->length)
    return (Result){0, range_error(index, list->length - 1)};
  return (Result){list->values[index], NULL};
}
static int64_t passed;
static __attribute__((noinline)) Result pass(
    const List *list, int64_t index, int64_t depth) {
  if (depth == 0) return get(list, index);
  Result result = pass(list, index, depth - 1);
  if (result.error) passed++;
  return result;
}
static __attribute__((noinline)) Result burrow(
    const List *list, int64_t index, int64_t depth) {
  if (depth == 0) return get(list, index);
  Result result = burrow(list, index, depth - 1);
  if (!result.error) result.value++;
  return result;
}
static char *append(char *to, const char *text) {
  size_t length = strlen(text);
  memcpy(to, text, length);
  return to + length;
}
static char *number(char *to, int64_t value) {
  char digits[20];
  int count = 0;
  uint64_t rest = value;
  if (value < 0) {
    *to++ = '-';
    rest = -rest;
  }
  do digits[count++] = '0' + rest % 10;
  while (rest /= 10);
  while (count > 0) *to++ = digits[--count];
  return to;
}
static char *error_text(const Error *error) {
  char *text = allocate(128), *to = append(text, "RangeError (index): ");
  to = append(to, "Index out of range: index should be less than ");
  to = append(number(to, error->end + 1), ": ");
  *number(to, error->value) = 0;
  return text;
}
typedef struct Name { uintptr_t start; const char *text; } Name;
static int by_start(const void *a, const void *b) {
  uintptr_t left = ((const Name *)a)->start, right = ((const Name *)b)->start;
  return left < right ? -1 : left > right;
}
static Name names[] = {
    {(uintptr_t)range_error, "RangeError"}, {(uintptr_t)get, "List.[]"},
    {(uintptr_t)pass, "pass"}, {(uintptr_t)burrow, "burrow"},
    {(uintptr_t)run, "main"}};
enum { NAMES = sizeof(names) / sizeof(*names) };
static const char *name_of(void *address) {
  int low = 0, high = NAMES;
  while (high - low > 1) {
    int middle = (low + high) / 2;
    if (names[middle].start <= (uintptr_t)address) low = middle;
    else high = middle;
  }
  return names[low].text;
}
static char *trace_text(const Trace *trace) {
  char *text = allocate(trace->count * 32 + 1), *to = text;
  for (int i = 0; i < trace->count; i++) {
    *to++ = '#';
    to = append(number(to, i), " ");
    to = append(to, name_of(trace->addresses[i]));
    *to++ = '\n';
  }
  *to = 0;
  return text;
}
int64_t run(int64_t n, int kind, const int64_t *values, int64_t length) {
  List list = {length, values};
  Trace *kept = NULL;
  int64_t total = 0;
  last = ((Frame *)__builtin_frame_address(0))->caller;
  traced = kind == TRACE || kind == RENDER;
  if (kind == RENDER) qsort(names, NAMES, sizeof(Name), by_start);
  for (int64_t i = 0; i < n; i++) {
    int64_t index = 10 + (i & 7);
    Result result = kind == VALUE || kind == TEXT ? get(&list, index)
        : kind == RETHROW ? pass(&list, index, 8) : burrow(&list, index, 16);
    Error *error = result.error;
    if (!error) {
      total += result.value;
      continue;
    }
    if (kind == VALUE) {
      total += error->value + error->end;
    } else if (kind == TEXT || kind == RENDER) {
      char *text = kind == TEXT ? error_text(error) : trace_text(error->trace);
      total += *text != 0;
      free(text);
    } else {
      total += error->value;
    }
    if (kind == TRACE) {
      free(kept);
      kept = error->trace;
    } else {
      free(error->trace);
    }
    free(error);
  }
  free(kept);
  return total + passed;
}
```
