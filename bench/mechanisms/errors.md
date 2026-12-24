# Errors, their text and their traces

A read of a list with ten elements at the indices 10 to 17 fails. The programs
catch [the error](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/errors.dart#L241-L242) and add up
its value and its end (`value`), or ask for its text, which is free, and count
those that are not empty (`text`). Eight functions catch it and [throw it
again](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19093-L19130) before the last handler takes the value (`rethrow`).
[Its trace](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/stacktrace.dart#L7-L13) from under 16
calls is only kept (`trace`), or its text asked for too (`render`). [Classes
of the program](exceptions.md) are thrown elsewhere.

The mean index is 13.5 and the end 9, which gives 22.5 for each read, and 13.5
where only the value counts. The rethrows add eight each, and the texts one.

An error in the C is a structure from `malloc`, given back by its handler, and
a function returns it beside its value. Only the programs that ask for a trace
record one. It holds the return addresses from the chain of frames, and its
text finds the function of each by a binary search in a table of the names.

## Native measurements

At [3107903f6](https://github.com/medz/dartc/commit/3107903f6) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `value 20000000` | 1504 M | 1420 M | 1.06 | 425 ms | 185 ms | 2.30 |
| `text 4000000` | 810 M | 609 M | 1.33 | 225 ms | 82 ms | 2.74 |
| `rethrow 4000000` | 766 M | 382 M | 2.01 | 212 ms | 64 ms | 3.31 |
| `trace 4000000` | 553 M | 781 M | 0.71 | 152 ms | 126 ms | 1.21 |
| `render 400000` | 183 M | 389 M | 0.47 | 46 ms | 77 ms | 0.60 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.2 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 20,916 / 2,492 | 22,272 / 3,280 | 23,952 / 2,501 |
| File | 49,640 / 50,912 | 34,960 / 72,304 | 36,456 / 17,304 |

A value that is only caught costs the construction, the trace and the search for
its handler. The C returns a code, and this program records no trace there. The
trace takes 33 of the 75 cycles of `value` on macOS, since another clause of the
program reads one. dartc takes as long on both systems. The ratios differ
because the C does: `malloc` and `free` of the GNU library take half the time of
those of macOS.
A round of `rethrow` throws nine times. The instruction after each call tells
where the handler is, so another function with a handler adds about 10 cycles.
The C tests one more result.
Text is made only where the program asks for it, by one join of its parts. The C
knows how long most of them are, writes the digits in place and asks for the kind
of the round once, where the program compares two strings.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `value 20000000` | 1428 M | 1439 M | 1.01 | 207 ms | 207 ms | 1.00 |
| `text 4000000` | 629 M | 631 M | 1.00 | 95.5 ms | 92.8 ms | 0.97 |
| `rethrow 4000000` | 388 M | 390 M | 1.01 | 66.0 ms | 69.3 ms | 1.05 |
| `trace 4000000` | 785 M | 796 M | 1.01 | 137 ms | 138 ms | 1.00 |
| `render 400000` | 397 M | 259 M | 0.65 | 84.8 ms | 57.9 ms | 0.68 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 2,492 / 2,152 | 3,280 / 2,960 | 2,501 / 2,325 |
| File | 50,904 / 50,840 | 72,312 / 72,232 | 17,304 / 17,176 |

The assembly replaces the text of a trace, which joins short names. The C calls
`strlen` and `memcpy` for each, 27% of its time. The other four programs share
the C. The allocator takes 95% of the time of `value`, 88% of `text` and 73% of
`trace`, whose loop loads two words and stores one for a frame. A function of
`rethrow` does what an author would write after its call:

```text
cbz  x1, 1f        ; no error
adrp x8, passed
ldr  x9, [x8, #:lo12:passed]
add  x9, x9, #1
str  x9, [x8, #:lo12:passed]
```

The C of this table keeps the functions apart that the assembly replaces.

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
static const char *name_of(const Name *names, int count, void *address) {
  int low = 0, high = count;
  while (high - low > 1) {
    int middle = (low + high) / 2;
    if (names[middle].start <= (uintptr_t)address) low = middle;
    else high = middle;
  }
  return names[low].text;
}
HOT char *trace_text(const Trace *trace, const Name *names, int count) {
  char *text = allocate(trace->count * 32 + 1), *to = text;
  for (int i = 0; i < trace->count; i++) {
    *to++ = '#';
    to = append(number(to, i), " ");
    to = append(to, name_of(names, count, trace->addresses[i]));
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
      char *text = kind == TEXT ? error_text(error) : trace_text(error->trace, names, NAMES);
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

## AArch64

```asm arm64.S
#include "control.h"
/* x3 is where to write, x4 and x5 are the address and its end, x6 the number
   of the frame, x7 the names and x8 how many there are. */
.globl NAME(trace_text)
NAME(trace_text):
  stp x29, x30, [sp, #-48]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  str x21, [sp, #32]
  mov x19, x0
  mov x20, x1
  mov w21, w2
  ldrsw x9, [x0]
  lsl x0, x9, #5
  add x0, x0, #1
  bl NAME(malloc)
  cbz x0, 7f
  mov x3, x0
  ldrsw x9, [x19], #8
  mov x4, x19
  add x5, x19, x9, lsl #3
  mov w6, #0
  mov x7, x20
  mov x8, x21
  cmp x4, x5
  b.eq 6f
1:
  mov w9, #'#'
  strb w9, [x3], #1
  cmp w6, #10
  b.lo 2f
  mov w10, #205
  mul w10, w6, w10
  lsr w10, w10, #11
  mov w11, #10
  msub w11, w10, w11, w6
  add w10, w10, #'0'
  strb w10, [x3], #1
  b 3f
2:
  mov w11, w6
3:
  add w11, w11, #'0'
  orr w11, w11, #0x2000
  strh w11, [x3], #2
  /* The last name whose function begins before the address. */
  ldr x9, [x4], #8
  mov x10, #0
  mov x11, x8
  b 5f
4:
  add x12, x10, x11
  lsr x12, x12, #1
  lsl x13, x12, #4
  ldr x13, [x7, x13]
  cmp x13, x9
  csel x10, x12, x10, ls
  csel x11, x11, x12, ls
5:
  sub x12, x11, x10
  cmp x12, #1
  b.gt 4b
  add x10, x7, x10, lsl #4
  ldr x10, [x10, #8]
  ldrb w9, [x10], #1
  cbz w9, 9f
8:
  strb w9, [x3], #1
  ldrb w9, [x10], #1
  cbnz w9, 8b
9:
  mov w9, #'\n'
  strb w9, [x3], #1
  add w6, w6, #1
  cmp x4, x5
  b.ne 1b
6:
  strb wzr, [x3]
  ldr x21, [sp, #32]
  ldp x19, x20, [sp, #16]
  ldp x29, x30, [sp], #48
  ret
7:
  bl NAME(exhausted)
```

## System V AMD64

```asm x64.S
#include "control.h"
/* rdi is where to write, rbx and rbp are the address and its end, esi is the
   number of the frame, r12 has the names and r13 how many there are. */
.globl trace_text
.hidden trace_text
trace_text:
  push %rbp
  push %rbx
  push %r12
  push %r13
  push %rax
  mov %rdi, %rbx
  mov %rsi, %r12
  mov %edx, %r13d
  movslq (%rdi), %rdi
  lea 8(%rbx,%rdi,8), %rbp
  add $8, %rbx
  shl $5, %rdi
  inc %rdi
  call malloc@PLT
  test %rax, %rax
  je 7f
  mov %rax, %rdi
  xor %esi, %esi
  cmp %rbp, %rbx
  je 6f
1:
  movb $'#', (%rdi)
  inc %rdi
  mov %esi, %ecx
  cmp $10, %esi
  jb 2f
  imul $205, %esi, %edx
  shr $11, %edx
  imul $10, %edx, %r8d
  sub %r8d, %ecx
  add $'0', %edx
  mov %dl, (%rdi)
  inc %rdi
2:
  add $0x2030, %ecx
  mov %cx, (%rdi)
  add $2, %rdi
  /* The last name whose function begins before the address. */
  mov (%rbx), %r8
  add $8, %rbx
  xor %ecx, %ecx
  mov %r13, %rdx
  jmp 4f
3:
  lea (%rcx,%rdx), %r9
  shr %r9
  mov %r9, %r10
  shl $4, %r10
  cmp %r8, (%r12,%r10)
  cmovbe %r9, %rcx
  cmova %r9, %rdx
4:
  mov %rdx, %r9
  sub %rcx, %r9
  cmp $1, %r9
  jg 3b
  shl $4, %rcx
  mov 8(%r12,%rcx), %rcx
  movzbl (%rcx), %edx
  test %dl, %dl
  je 9f
8:
  mov %dl, (%rdi)
  inc %rdi
  inc %rcx
  movzbl (%rcx), %edx
  test %dl, %dl
  jne 8b
9:
  movb $'\n', (%rdi)
  inc %rdi
  inc %esi
  cmp %rbp, %rbx
  jne 1b
6:
  movb $0, (%rdi)
  pop %rdx
  pop %r13
  pop %r12
  pop %rbx
  pop %rbp
  ret
7:
  call exhausted
```
