# Seeded random numbers

[A seed gives the same numbers each
time](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/math/random.dart#L7-L31), and which ones they are
is free. The programs draw numbers below 1,000 from one generator (`draw`) or
the first number of as many (`create`), and tell whether each was in range and
their mean within one of 499.5. Its standard error is 0.09 for ten million
draws.

Both use SplitMix64. A number is the upper half of the product of the bound
and 32 random bits. One more draw replaces those that would favor a number.

## Native measurements

At [15e37814d](https://github.com/medz/dartc/commit/15e37814d) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `draw 200000000` | 992 M | 1181 M | 0.84 | 262 ms | 268 ms | 0.98 |
| `create 200000000` | 1101 M | 1181 M | 0.93 | 315 ms | 284 ms | 1.11 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.2 / 1.5 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 17,832 / 652 | 19,184 / 928 | 20,960 / 875 |
| File | 49,657 / 33,888 | 30,608 / 70,672 | 32,120 / 16,144 |

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `draw 200000000` | 1178 M | 909 M | 0.77 | 273 ms | 255 ms | 0.94 |
| `create 200000000` | 1177 M | 915 M | 0.78 | 297 ms | 266 ms | 0.89 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 652 / 608 | 928 / 880 | 875 / 805 |
| File | 33,880 / 33,880 | 70,672 / 70,648 | 16,144 / 16,112 |

The assembly has a loop for each program, where the C chooses the generator with
two instructions in each round. The step, the mixing and the test for another
draw are the same.

## Program and expected output

```dart program.dart
// Arguments: draw 200000000
// Arguments: create 200000000

import 'dart:math';

void main(List<String> args) {
  final n = int.parse(args[1]);
  final bound = args.length * 500;
  var sum = 0, least = bound, greatest = 0;
  final one = Random(n), shared = args[0] == 'draw';
  for (var i = 0; i < n; i++) {
    final value = (shared ? one : Random(i)).nextInt(bound);
    sum += value;
    if (value < least) least = value;
    if (value > greatest) greatest = value;
  }
  print('$least $greatest ${(2 * sum - 999 * n).abs() < 2 * n}');
}
```

```text stdout
0 999 true
```

## Common native caller

```c caller.c
#include "caller.h"
extern void run(int64_t, uint64_t, bool, int64_t *);
int main(int argc, char **argv) {
  int64_t n = input(argv[2]), found[3];
  run(n, (argc - 1) * 500, argv[1][0] == 'd', found);
  int64_t off = 2 * found[2] - 999 * n;
  bool centered = (off < 0 ? -off : off) < 2 * n;
  printf("%lld %lld %s\n", (long long)found[0], (long long)found[1],
         centered ? "true" : "false");
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
typedef struct Random { uint64_t state; } Random;
static uint64_t next_word(Random *random) {
  uint64_t word = random->state += 0x9e3779b97f4a7c15;
  word = (word ^ word >> 30) * 0xbf58476d1ce4e5b9;
  word = (word ^ word >> 27) * 0x94d049bb133111eb;
  return word ^ word >> 31;
}
static int64_t next_int(Random *random, uint64_t max) {
  if (max - 1 >= (uint64_t)1 << 32) outside();
  uint64_t product = (next_word(random) >> 32) * max;
  if ((uint32_t)product < max) {
    uint64_t excess = ((uint64_t)1 << 32) % max;
    while ((uint32_t)product < excess)
      product = (next_word(random) >> 32) * max;
  }
  return product >> 32;
}
void run(int64_t n, uint64_t bound, bool shared, int64_t *found) {
  Random one = {n};
  int64_t sum = 0, least = bound, greatest = 0;
  for (int64_t i = 0; i < n; i++) {
    Random own = {i};
    int64_t value = next_int(shared ? &one : &own, bound);
    sum += value;
    if (value < least) least = value;
    if (value > greatest) greatest = value;
  }
  found[0] = least;
  found[1] = greatest;
  found[2] = sum;
}
```

## AArch64

```asm arm64.S
#include "control.h"
/* x1 is the bound, x2 the products that favor a number, x3 where the result
   goes. x4 is the state of the generator and x5 its step, x6 and x7 are the
   factors that mix it. x8 is the sum, x9 the least and x10 the greatest. x11 is
   the seed of the next generator. */
.macro DRAW
  add x4, x4, x5
  eor x12, x4, x4, lsr #30
  mul x12, x12, x6
  eor x12, x12, x12, lsr #27
  mul x12, x12, x7
  eor x12, x12, x12, lsr #31
  lsr x12, x12, #32
  mul x12, x12, x1
  cmp x2, w12, uxtw
.endm
.macro COUNT
  lsr x12, x12, #32
  add x8, x8, x12
  cmp x12, x9
  csel x9, x12, x9, lo
  cmp x12, x10
  csel x10, x12, x10, hi
  subs x0, x0, #1
.endm
.macro CONSTANT register, a, b, c, d
  movz \register, #\a
  movk \register, #\b, lsl #16
  movk \register, #\c, lsl #32
  movk \register, #\d, lsl #48
.endm
.globl NAME(run)
NAME(run):
  sub x4, x1, #1
  lsr x4, x4, #32
  cbnz x4, 5f
  mov w12, w2
  mov x4, #0x100000000
  udiv x2, x4, x1
  msub x2, x2, x1, x4
  CONSTANT x5, 0x7c15, 0x7f4a, 0x79b9, 0x9e37
  CONSTANT x6, 0xe5b9, 0x1ce4, 0x476d, 0xbf58
  CONSTANT x7, 0x11eb, 0x1331, 0x49bb, 0x94d0
  mov x4, x0
  mov x8, #0
  mov x9, x1
  mov x10, #0
  mov x11, #0
  cmp x0, #0
  b.le 4f
  cbz w12, 2f
.p2align 4
1:
  DRAW
  b.hi 1b
  COUNT
  b.ne 1b
  b 4f
2:
  mov x4, x11
  add x11, x11, #1
3:
  DRAW
  b.hi 3b
  COUNT
  b.ne 2b
4:
  stp x9, x10, [x3]
  str x8, [x3, #16]
  ret
5:
  stp x29, x30, [sp, #-16]!
  bl NAME(outside)
```

## System V AMD64

```asm x64.S
#include "control.h"
/* rsi is the bound, r14 the products that favor a number, rcx where the result
   goes. r8 is the state of the generator and r9 its step, r10 and r11 are the
   factors that mix it. rbx is the sum, rbp the least and r12 the greatest. r13
   is the seed of the next generator. */
.macro DRAW
  add %r9, %r8
  mov %r8, %rax
  shr $30, %rax
  xor %r8, %rax
  imul %r10, %rax
  mov %rax, %rdx
  shr $27, %rdx
  xor %rdx, %rax
  imul %r11, %rax
  mov %rax, %rdx
  shr $31, %rdx
  xor %rdx, %rax
  shr $32, %rax
  imul %rsi, %rax
  mov %eax, %edx
  cmp %r14, %rdx
.endm
.macro COUNT
  shr $32, %rax
  add %rax, %rbx
  cmp %rbp, %rax
  cmovb %rax, %rbp
  cmp %r12, %rax
  cmova %rax, %r12
  dec %rdi
.endm
.globl run
run:
  push %rbx
  push %rbp
  push %r12
  push %r13
  push %r14
  lea -1(%rsi), %rax
  shr $32, %rax
  jne 5f
  mov %edx, %r8d
  mov $1, %eax
  shl $32, %rax
  xor %edx, %edx
  div %rsi
  mov %rdx, %r14
  movabs $0x9e3779b97f4a7c15, %r9
  movabs $0xbf58476d1ce4e5b9, %r10
  movabs $0x94d049bb133111eb, %r11
  xor %ebx, %ebx
  mov %rsi, %rbp
  xor %r12d, %r12d
  xor %r13d, %r13d
  test %rdi, %rdi
  jle 4f
  test %r8b, %r8b
  mov %rdi, %r8
  je 2f
.p2align 4
1:
  DRAW
  jb 1b
  COUNT
  jne 1b
  jmp 4f
2:
  mov %r13, %r8
  inc %r13
3:
  DRAW
  jb 3b
  COUNT
  jne 2b
4:
  mov %rbp, (%rcx)
  mov %r12, 8(%rcx)
  mov %rbx, 16(%rcx)
  pop %r14
  pop %r13
  pop %r12
  pop %rbp
  pop %rbx
  ret
5:
  call outside
```
