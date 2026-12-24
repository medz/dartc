# A generator consumed in a loop

A `sync*` function yields the numbers of a Collatz sequence, and a loop
counts them and keeps the greatest. [The body starts when the loop asks for
the first value](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12780-L12782). It goes on after the yield when the
loop asks for the next.

The length and the greatest number of a sequence follow from those of its
second number. The answer adds up the lengths for 1 to 500,000 in that way.

The generator never escapes, so it takes no memory. The C keeps its
position, tests it before each value and keeps that test in the machine
code. The assembly goes on at the one place where the position can be, which
needs no test.

## Native measurements

At [15e37814d](https://github.com/medz/dartc/commit/15e37814d) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `500000` | 207 M | 203 M | 1.02 | 56.1 ms | 71.4 ms | 0.79 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 1.5 / 1.5 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 17,772 / 272 | 19,120 / 536 | 20,752 / 455 |
| File | 49,641 / 33,616 | 30,608 / 70,520 | 31,976 / 16,016 |

The generator becomes part of the loop, so nothing of its state is left to test.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `500000` | 205 M | 200 M | 0.98 | 71.6 ms | 54.9 ms | 0.77 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 272 / 220 | 536 / 492 | 455 / 411 |
| File | 33,616 / 33,616 | 70,520 / 70,624 | 16,016 / 15,984 |

## Program and expected output

```dart program.dart
// Arguments: 500000

Iterable<int> hailstones(int n) sync* {
  while (n != 1) {
    yield n;
    n = n.isEven ? n ~/ 2 : 3 * n + 1;
  }
  yield 1;
}

void main(List<String> args) {
  final limit = int.parse(args[0]);
  var length = 0;
  var highest = 0;
  for (var start = 1; start <= limit; start++) {
    for (final value in hailstones(start)) {
      length++;
      if (value > highest) highest = value;
    }
  }
  print(length);
  print(highest);
}
```

```text stdout
62634795
24648077896
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t run(int64_t, int64_t *);
int main(int argc, char **argv) {
  int64_t highest = 0;
  int64_t length = run(input(argv[1]), &highest);
  printf("%lld\n%lld\n", (long long)length, (long long)highest);
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
typedef struct Hailstones {
  enum { START, STONE, LAST } state;
  int64_t n, current;
} Hailstones;
static bool next(Hailstones *stones) {
  if (stones->state == LAST) return false;
  if (stones->state == STONE)
    stones->n = stones->n & 1 ? 3 * stones->n + 1 : stones->n / 2;
  stones->current = stones->n;
  stones->state = stones->n == 1 ? LAST : STONE;
  return true;
}
int64_t run(int64_t limit, int64_t *highest) {
  int64_t length = 0, high = 0;
  for (int64_t start = 1; start <= limit; start++) {
    Hailstones stones = {START, start};
    while (next(&stones)) {
      length++;
      if (stones.current > high) high = stones.current;
    }
  }
  *highest = high;
  return length;
}
```

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
/* The loop resumes the generator at the one place where it goes on, so no
   register holds its state. */
.globl NAME(run)
NAME(run):
  mov x8, x0
  mov x0, #0
  mov x9, #0
  mov x10, #1
  cmp x8, #0
  b.le Ldone
Lstart:
  mov x11, x10
Lvalue:
  add x0, x0, #1
  cmp x11, x9
  csel x9, x11, x9, gt
  cmp x11, #1
  b.eq Llast
  add x12, x11, x11, lsl #1
  tst x11, #1
  asr x11, x11, #1
  csinc x11, x11, x12, eq
  b Lvalue
Llast:
  add x10, x10, #1
  cmp x10, x8
  b.le Lstart
Ldone:
  str x9, [x1]
  ret
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
/* The loop resumes the generator at the one place where it goes on, so no
   register holds its state. */
.globl NAME(run)
NAME(run):
  xor %eax, %eax
  xor %ecx, %ecx
  mov $1, %edx
  test %rdi, %rdi
  jle .Ldone
.Lstart:
  mov %rdx, %r8
.Lvalue:
  inc %rax
  cmp %rcx, %r8
  cmovg %r8, %rcx
  cmp $1, %r8
  je .Llast
  lea 1(%r8,%r8,2), %r9
  sar $1, %r8
  cmovc %r9, %r8
  jmp .Lvalue
.Llast:
  inc %rdx
  cmp %rdi, %rdx
  jle .Lstart
.Ldone:
  mov %rcx, (%rsi)
  ret
```
