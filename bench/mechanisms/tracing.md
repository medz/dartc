# A timed function without a tool

[`Timeline.timeSync`](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/developer/timeline.dart#L174-L176)
calls a function between two events. No tool can attach to these programs, so
nothing is recorded, and the C only calls through a pointer.

The function counts its calls and gives the number of the call (`value`), or
throws it for the caller to catch (`throw`). The sum for n calls is
n(n + 1)/2. An error in the C is an object in the memory of a round.

## Native measurements

At [4bef3b88c](https://github.com/medz/dartc/commit/4bef3b88c) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `value 200000000` | 606 M | 607 M | 1.00 | 175 ms | 230 ms | 0.76 |
| `throw 5000000` | 130 M | 21.5 M | 6.05 | 33.7 ms | 13.3 ms | 2.53 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.2 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 17,976 / 460 | 19,328 / 784 | 20,880 / 676 |
| File | 49,641 / 33,840 | 31,632 / 70,880 | 32,616 / 16,280 |

Without a tool `timeSync` only calls its function. The throwing case has the
search for a handler, and the C a returned code.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `value 200000000` | 608 M | 609 M | 1.00 | 231 ms | 171 ms | 0.74 |
| `throw 5000000` | 21.6 M | 21.6 M | 1.00 | 13.3 ms | 11.7 ms | 0.88 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 460 / 400 | 784 / 692 | 676 / 627 |
| File | 33,848 / 33,784 | 70,880 / 70,840 | 16,280 / 16,160 |

The assembly makes the same call and takes the same branches. GCC also copies
the position in the memory to the stack in each round, and the assembly has it
in registers. Both can take twice the cycles while the machine is busy.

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

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
Lexhausted:
  bl NAME(exhausted)
#ifdef __APPLE__
#define LOW(x) x@PAGEOFF
#define PAGE(x) x@PAGE
#else
#define LOW(x) :lo12:x
#define PAGE(x) x
#endif
/* x0 and x1 are the memory left and its limit, x3 the sum, x4 what is left to
   do and x5 the work. A result is in x6, and what was thrown in x7 or zero. */
Lnext:
  adrp x2, PAGE(Lcalls)
  ldr x6, [x2, LOW(Lcalls)]
  add x6, x6, #1
  str x6, [x2, LOW(Lcalls)]
  mov x7, #0
  ret
Lfail:
  sub x8, x1, x0
  cmp x8, #8
  b.lo Lexhausted
  adrp x2, PAGE(Lcalls)
  ldr x6, [x2, LOW(Lcalls)]
  add x6, x6, #1
  str x6, [x2, LOW(Lcalls)]
  mov x7, x0
  str x6, [x7]
  ret
.globl NAME(run)
NAME(run):
  stp x29, x30, [sp, #-16]!
  mov x29, sp
  adr x5, Lnext
  adr x6, Lfail
  cmp w2, #0
  csel x5, x6, x5, ne
  mov x4, x1
  ldp x0, x1, [x0]
  mov x3, #0
  cmp x4, #0
  b.le 3f
  b 2f
1:
  ldr x6, [x7]
  add x3, x3, x6
  subs x4, x4, #1
  b.eq 3f
2:
  blr x5
  cbnz x7, 1b
  add x3, x3, x6
  subs x4, x4, #1
  b.ne 2b
3:
  mov x0, x3
  ldp x29, x30, [sp], #16
  ret
#ifdef __APPLE__
.zerofill __DATA,__bss,Lcalls,8,3
#else
.lcomm Lcalls, 8
#endif
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
/* rdi and rsi are the memory left and its limit, rcx the sum, r8 what is left
   to do and r9 the work. A result is in rax, and what was thrown in rdx or
   zero. */
.Lnext:
  mov .Lcalls(%rip), %rax
  inc %rax
  mov %rax, .Lcalls(%rip)
  xor %edx, %edx
  ret
.p2align 4
.Lfail:
  mov %rsi, %rdx
  sub %rdi, %rdx
  cmp $8, %rdx
  jb exhausted
  mov .Lcalls(%rip), %rax
  inc %rax
  mov %rax, .Lcalls(%rip)
  mov %rdi, %rdx
  mov %rax, (%rdx)
  ret
.p2align 4
.globl NAME(run)
NAME(run):
  sub $8, %rsp
  lea .Lnext(%rip), %r9
  lea .Lfail(%rip), %rax
  test %dl, %dl
  cmovne %rax, %r9
  mov %rsi, %r8
  mov 8(%rdi), %rsi
  mov (%rdi), %rdi
  xor %ecx, %ecx
  test %r8, %r8
  jle 3f
  jmp 2f
.p2align 4
1:
  mov (%rdx), %rax
  add %rax, %rcx
  dec %r8
  je 3f
2:
  call *%r9
  test %rdx, %rdx
  jne 1b
  add %rax, %rcx
  dec %r8
  jne 2b
3:
  mov %rcx, %rax
  add $8, %rsp
  ret
.lcomm .Lcalls, 8
```
