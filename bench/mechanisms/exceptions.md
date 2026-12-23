# Throwing and catching

A search recurs eight calls deep. For one key in four it throws an object of
one class, for one in four an object of another, and otherwise it returns.
Every call adds one to what it gets. [The first clause whose type fits
catches the object](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19276-L19281).

The keys below n fall into four groups by their remainder k. They give 2k,
-k, k + 8 and k + 8.

Nothing asks for the stack trace. A call returns a value and the thrown
object, if any, in two registers, and each caller tests for the object. It
is allocated with a check of the memory limit, holds its class and dies when
the clause ends. The recursion and the test in each call remain in the C,
which copies the heap for each key. The assembly has no copy and gives the
memory back after a catch.

## Native measurements

At [7d93c96f7](https://github.com/medz/dartc/commit/7d93c96f7) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `5000000 8` | 386 M | 181 M | 2.13 | 109 ms | 38 ms | 2.87 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.2 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 17,596 / 592 | 18,944 / 1,212 | 20,608 / 1,005 |
| File | 49,641 / 33,840 | 30,864 / 70,824 | 32,152 / 16,256 |

The search starts at the caller of the function that throws and looks up the
return address of each frame. It finds the word of the range of code that the
address is in, from the first range of a part of the code on. The counters of the
processor show no wait for memory: about 60% of what it could begin is lost
while it fetches the next instructions, and that grows with the ranges that the
search passes. So the place of `find` in the program matters. The compiler before
these commits takes 297 M for this program where `find` is in the second range of
its part and 400 M where it is in the fifth, as in the libraries of today. A call
that returns pays nothing for a throw. The C tests what every call returned.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `5000000 8` | 183 M | 141 M | 0.77 | 37.3 ms | 39.0 ms | 1.04 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 592 / 480 | 1,212 / 808 | 1,005 / 646 |
| File | 33,840 / 33,824 | 70,824 / 71,000 | 16,256 / 16,192 |

## Program and expected output

```dart program.dart
// Arguments: 5000000 8

final class Missing(final int key) implements Exception;

final class Refused(final int code) implements Exception;

int find(int depth, int key) {
  if (depth > 0) return find(depth - 1, key) + 1;
  return switch (key % 4) {
    0 => throw Missing(key),
    1 => throw Refused(key),
    _ => key,
  };
}

int attempt(int depth, int key) {
  try {
    return find(depth, key);
  } on Missing catch (missing) {
    return 2 * missing.key;
  } on Refused catch (refused) {
    return -refused.code;
  }
}

void main(List<String> args) {
  final n = int.parse(args[0]);
  final depth = int.parse(args[1]);
  var total = 0;
  for (var key = 0; key < n; key++) {
    total += attempt(depth, key);
  }
  print(total);
}
```

```text stdout
9375017500000
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t run(Heap *, int64_t, int64_t);
int main(int argc, char **argv) {
  Heap heap = reserve();
  int64_t n = input(argv[1]), depth = input(argv[2]);
  printf("%lld\n", (long long)run(&heap, n, depth));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
typedef struct Thrown { enum { MISSING, REFUSED } class; int64_t key; } Thrown;
typedef struct Result { int64_t value; Thrown *thrown; } Result;
static Result throw(Heap *heap, int class, int64_t key) {
  Thrown *thrown = take(heap, sizeof(Thrown));
  *thrown = (Thrown){class, key};
  return (Result){0, thrown};
}
static Result find(Heap *heap, int64_t depth, int64_t key) {
  if (depth > 0) {
    Result found = find(heap, depth - 1, key);
    if (found.thrown) return found;
    return (Result){found.value + 1, NULL};
  }
  switch (key & 3) {
    case 0: return throw(heap, MISSING, key);
    case 1: return throw(heap, REFUSED, key);
    default: return (Result){key, NULL};
  }
}
static int64_t attempt(Heap heap, int64_t depth, int64_t key) {
  Result found = find(&heap, depth, key);
  if (!found.thrown) return found.value;
  Thrown *thrown = found.thrown;
  return thrown->class == MISSING ? 2 * thrown->key : -thrown->key;
}
int64_t run(Heap *heap, int64_t n, int64_t depth) {
  int64_t total = 0;
  for (int64_t key = 0; key < n; key++) total += attempt(*heap, depth, key);
  return total;
}
```

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
/* Finds the key x2 through x1 calls. Returns it in x0, or the thrown
   object in x1. Changes x8 and x9. */
Lfind:
  cmp x1, #0
  b.le Lbottom
  str x30, [sp, #-16]!
  sub x1, x1, #1
  bl Lfind
  cmp x1, #0
  cinc x0, x0, eq
  ldr x30, [sp], #16
  ret
Lbottom:
  and x8, x2, #3
  cmp x8, #1
  b.ls Lthrow
  mov x0, x2
  mov x1, #0
  ret
/* The remainder is also the number of the class. */
Lthrow:
  ldp x1, x9, [x10]
  sub x9, x9, x1
  cmp x9, #16
  b.lo Lexhausted
  add x9, x1, #16
  str x9, [x10]
  stp x8, x2, [x1]
  ret
/* x2 key, x10 heap, x11 n, x12 depth, x13 total, x14 start. */
.globl NAME(run)
NAME(run):
  stp x29, x30, [sp, #-16]!
  mov x29, sp
  mov x10, x0
  mov x11, x1
  mov x12, x2
  mov x13, #0
  mov x2, #0
  cmp x11, #0
  b.le Ldone
Lattempt:
  ldr x14, [x10]
  mov x1, x12
  bl Lfind
  cbnz x1, Lcatch
Lcaught:
  add x13, x13, x0
  add x2, x2, #1
  cmp x2, x11
  b.lt Lattempt
Ldone:
  mov x0, x13
  ldp x29, x30, [sp], #16
  ret
Lcatch:
  ldp x8, x9, [x1]
  lsl x0, x9, #1
  cmp x8, #0
  csneg x0, x0, x9, eq
  str x14, [x10]
  b Lcaught
Lexhausted:
  bl NAME(exhausted)
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
/* Finds the key rsi through rdi calls. Returns it in rax, or the thrown
   object in rdx. Changes rcx, rdi and r9. */
.Lfind:
  test %rdi, %rdi
  jle .Lbottom
  dec %rdi
  call .Lfind
  cmp $1, %rdx
  adc $0, %rax
  ret
.Lbottom:
  mov %esi, %ecx
  and $3, %ecx
  cmp $1, %ecx
  jbe .Lthrow
  mov %rsi, %rax
  xor %edx, %edx
  ret
/* The remainder is also the number of the class. */
.Lthrow:
  mov (%r8), %rdx
  mov 8(%r8), %r9
  sub %rdx, %r9
  cmp $16, %r9
  jb .Lexhausted
  lea 16(%rdx), %r9
  mov %r9, (%r8)
  mov %rcx, (%rdx)
  mov %rsi, 8(%rdx)
  ret
/* rsi key, r8 heap, r10 n, r11 depth, rbx total, rbp start. */
.p2align 4
.globl NAME(run)
NAME(run):
  push %rbx
  push %rbp
  mov %rdi, %r8
  mov %rsi, %r10
  mov %rdx, %r11
  xor %ebx, %ebx
  xor %esi, %esi
  test %r10, %r10
  jle .Ldone
.Lattempt:
  mov (%r8), %rbp
  mov %r11, %rdi
  call .Lfind
  test %rdx, %rdx
  jne .Lcatch
.Lcaught:
  add %rax, %rbx
  inc %rsi
  cmp %r10, %rsi
  jl .Lattempt
.Ldone:
  mov %rbx, %rax
  pop %rbp
  pop %rbx
  ret
.Lcatch:
  mov 8(%rdx), %rcx
  lea (%rcx,%rcx), %rax
  neg %rcx
  cmpq $0, (%rdx)
  cmovne %rcx, %rax
  mov %rbp, (%r8)
  jmp .Lcaught
.Lexhausted:
  and $-16, %rsp
  call NAME(exhausted)
```
