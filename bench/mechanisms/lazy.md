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

At [31c99ba68](https://github.com/medz/dartc/commit/31c99ba68) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `never 50000000` | 634 M | 2423 M | 0.26 | 80.3 ms | 333 ms | 0.24 |
| `first 20000000` | 361 M | 1041 M | 0.35 | 100 ms | 146 ms | 0.69 |
| `part 20000000` | 701 M | 1271 M | 0.55 | 196 ms | 222 ms | 0.88 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.2 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 21,312 / 768 | 22,672 / 896 | 23,824 / 775 |
| File | 66,057 / 34,016 | 36,496 / 70,888 | 37,024 / 16,312 |

An iterator that nobody advances is only an allocation, and the C has the same
state with an indirect call.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `never 50000000` | 2442 M | 2477 M | 1.01 | 353 ms | 366 ms | 1.04 |
| `first 20000000` | 1044 M | 1010 M | 0.97 | 160 ms | 153 ms | 0.96 |
| `part 20000000` | 1292 M | 1180 M | 0.91 | 240 ms | 196 ms | 0.82 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 768 / 428 | 896 / 776 | 775 / 629 |
| File | 34,008 / 33,832 | 70,888 / 70,784 | 16,312 / 16,216 |

The assembly keeps the state of an iterator in registers, and a body goes on
where it left off without a test. `never` has none, and is the allocator in
both: of the C, 4% of the time is its own code, 11% in `first` and 24% in
`part`.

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

## AArch64

```asm arm64.S
#include "control.h"
/* An iterable has its body and its start. The body goes on at x10, leaves its
   next place there and its value in x23, and tells in w0 whether it has one.
   x19 is the end, x20 the count, x21 the round, x22 how many bodies started,
   x24 the sum and x25 the iterables that are kept. */
Lnumbers:
  add x22, x22, #1
  adr x10, 1f
  mov w0, #1
  ret
1:
  add x23, x23, #1
  mov w0, #1
  ret
.globl NAME(run)
NAME(run):
  stp x29, x30, [sp, #-208]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  stp x21, x22, [sp, #32]
  stp x23, x24, [sp, #48]
  str x25, [sp, #64]
  add x25, sp, #80
  movi v0.2d, #0
  stp q0, q0, [x25]
  stp q0, q0, [x25, #32]
  stp q0, q0, [x25, #64]
  stp q0, q0, [x25, #96]
  mov x19, x0
  mov x20, x1
  mov x21, #0
  mov x22, #0
  mov x24, #0
  cmp x0, #0
  b.le 4f
1:
  mov x0, #16
  bl NAME(malloc)
  cbz x0, 6f
  adr x9, Lnumbers
  stp x9, x21, [x0]
  and x9, x21, #15
  ldr x10, [x25, x9, lsl #3]
  str x0, [x25, x9, lsl #3]
  mov x0, x10
  bl NAME(free)
  cbz x20, 3f
  and x9, x21, #15
  ldr x9, [x25, x9, lsl #3]
  ldp x10, x23, [x9]
  mov x11, x20
2:
  blr x10
  cbz w0, 3f
  add x24, x24, x23
  subs x11, x11, #1
  b.ne 2b
3:
  add x21, x21, #1
  cmp x21, x19
  b.ne 1b
4:
  mov x19, #16
5:
  ldr x0, [x25], #8
  bl NAME(free)
  subs x19, x19, #1
  b.ne 5b
  add x0, x24, x22
  ldr x25, [sp, #64]
  ldp x23, x24, [sp, #48]
  ldp x21, x22, [sp, #32]
  ldp x19, x20, [sp, #16]
  ldp x29, x30, [sp], #208
  ret
6:
  bl NAME(exhausted)
```

## System V AMD64

```asm x64.S
#include "control.h"
/* An iterable has its body and its start. The body goes on at rdx, leaves its
   next place there and its value in r15, and tells in al whether it has one.
   rbx is the end, rbp the count, r12 the round, r13 how many bodies started,
   r14 the sum, and the stack has the iterables that are kept. */
.Lnumbers:
  inc %r13
  lea 1f(%rip), %rdx
  mov $1, %al
  ret
1:
  inc %r15
  mov $1, %al
  ret
.globl run
run:
  push %rbp
  push %rbx
  push %r12
  push %r13
  push %r14
  push %r15
  sub $136, %rsp
  mov %rdi, %rbx
  mov %rsi, %rbp
  mov %rsp, %rdi
  mov $16, %ecx
  xor %eax, %eax
  rep stosq
  xor %r12d, %r12d
  xor %r13d, %r13d
  xor %r14d, %r14d
  test %rbx, %rbx
  jle 4f
.p2align 4
1:
  mov $16, %edi
  call malloc@PLT
  test %rax, %rax
  je 6f
  lea .Lnumbers(%rip), %rcx
  mov %rcx, (%rax)
  mov %r12, 8(%rax)
  mov %r12d, %ecx
  and $15, %ecx
  mov (%rsp,%rcx,8), %rdi
  mov %rax, (%rsp,%rcx,8)
  mov %rax, %r15
  call free@PLT
  test %rbp, %rbp
  je 3f
  mov (%r15), %rdx
  mov 8(%r15), %r15
  mov %rbp, %rcx
2:
  call *%rdx
  test %al, %al
  je 3f
  add %r15, %r14
  dec %rcx
  jne 2b
3:
  inc %r12
  cmp %rbx, %r12
  jne 1b
4:
  xor %ebx, %ebx
5:
  mov (%rsp,%rbx,8), %rdi
  call free@PLT
  inc %ebx
  cmp $16, %ebx
  jne 5b
  lea (%r14,%r13), %rax
  add $136, %rsp
  pop %r15
  pop %r14
  pop %r13
  pop %r12
  pop %rbx
  pop %rbp
  ret
6:
  call exhausted
```
