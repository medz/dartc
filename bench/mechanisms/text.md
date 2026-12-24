# Building text

Each round writes the lines of a multiplication table to a `StringBuffer`
and reads the length and the middle unit of the result. [Interpolation
concatenates the parts in order](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L9775-L9776).

The answer comes from the same text formatted by another program: the sum of
the lengths, and h → 31h + unit modulo 2³² over the units in the middle.

Nothing observes the string of a line, so its parts go straight to the
buffer. One check a line covers its longest text, and the buffer moves to
twice the room when that does not fit. The result takes the storage of the
buffer. A number may be negative. Its digits come from the last to the first
by a multiplication for each, which remains in the C. Clang copies that code
for each of the three numbers. The assembly calls it.

## Native measurements

At [31c99ba68](https://github.com/medz/dartc/commit/31c99ba68) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `1000 5000` | 184 M | 170 M | 1.08 | 51.1 ms | 87.6 ms | 0.58 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.5 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 17,488 / 1,036 | 18,848 / 1,512 | 20,096 / 1,445 |
| File | 49,641 / 33,952 | 30,864 / 71,008 | 31,512 / 16,392 |

The controls for Linux call `memcpy` for each short part, which dartc copies in
place.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `1000 5000` | 170 M | 160 M | 0.94 | 87.6 ms | 87.1 ms | 0.99 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 1,036 / 796 | 1,512 / 1,128 | 1,445 / 1,033 |
| File | 33,952 / 33,952 | 71,008 / 71,176 | 16,392 / 16,304 |

## Program and expected output

```dart program.dart
// Arguments: 1000 5000

String table(int n, int factor) {
  final buffer = StringBuffer();
  for (var i = 1; i <= n; i++) {
    buffer.writeln('$i x $factor = ${i * factor}');
  }
  return buffer.toString();
}

void main(List<String> args) {
  final n = int.parse(args[0]);
  final factors = int.parse(args[1]);
  var length = 0;
  var hash = 0;
  for (var factor = 1; factor <= factors; factor++) {
    final text = table(n, factor);
    length += text.length;
    hash = (hash * 31 + text.codeUnitAt(text.length ~/ 2)) & 0xffffffff;
  }
  print(length);
  print(hash);
}
```

```text stdout
100185752
4044074450
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t run(Heap *, int64_t, int64_t, int64_t *);
int main(int argc, char **argv) {
  Heap heap = reserve();
  int64_t hash = 0, n = input(argv[1]), factors = input(argv[2]);
  int64_t length = run(&heap, n, factors, &hash);
  printf("%lld\n%lld\n", (long long)length, (long long)hash);
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <string.h>
typedef struct Text { char *units; int64_t length, capacity; } Text;
enum { digits = 20 };
/* Room for the three numbers of a line, what is between them and the space
   that the last one is written in. */
enum { line = 4 * digits + 7 };
static char *number(char *to, int64_t value) {
  char *end = to + digits, *first = end;
  uint64_t rest = value < 0 ? -(uint64_t)value : value;
  do *--first = '0' + rest % 10;
  while (rest /= 10);
  if (value < 0) *--first = '-';
  /* A copy of fixed size. What follows the number is overwritten. */
  memmove(to, first, digits);
  return to + (end - first);
}
static Text table(Heap heap, int64_t n, int64_t factor) {
  Text text = {take(&heap, 128), 0, 128};
  for (int64_t i = 1; i <= n; i++) {
    if (text.capacity - text.length < line) {
      text.units = widen(&heap, text.units, text.capacity);
      text.capacity *= 2;
    }
    char *to = number(text.units + text.length, i);
    to = number(memcpy(to, " x ", 3) + 3, factor);
    to = number(memcpy(to, " = ", 3) + 3, i * factor);
    *to++ = '\n';
    text.length = to - text.units;
  }
  return text;
}
int64_t run(Heap *heap, int64_t n, int64_t factors, int64_t *hash) {
  int64_t length = 0;
  for (int64_t factor = 1; factor <= factors; factor++) {
    Text text = table(*heap, n, factor);
    int64_t middle = text.length / 2;
    if (middle >= text.length) outside();
    length += text.length;
    *hash = (*hash * 31 + (uint8_t)text.units[middle]) & 0xffffffff;
  }
  return length;
}
```

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
/* Writes x10 in decimal at x9 and moves x9 behind it. The digits come from
   the last to the first, twenty units further on, and move back by a copy
   of fixed size. x14 divides by ten, w15 is ten. Changes x10 to x13 and
   v0. */
Lnumber:
  add x11, x9, #20
  cmp x10, #0
  cneg x12, x10, mi
1:
  umulh x13, x12, x14
  lsr x13, x13, #3
  msub w8, w13, w15, w12
  orr w8, w8, #48
  strb w8, [x11, #-1]!
  cmp x12, #10
  mov x12, x13
  b.hs 1b
  tbz x10, #63, 2f
  mov w8, #45
  strb w8, [x11, #-1]!
2:
  ldr q0, [x11]
  ldr w8, [x11, #16]
  str q0, [x9]
  str w8, [x9, #16]
  sub x11, x9, x11
  add x9, x9, x11
  add x9, x9, #20
  ret
/* x19 n, x20 factors, x21 hash address, x22 factor, x23 length of all
   texts, x24 units, x25 capacity, x26 i. The heap of a round is at sp + 80,
   the one to copy at sp + 96. x9 is where the next unit goes. */
.globl NAME(run)
NAME(run):
  stp x29, x30, [sp, #-112]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  stp x21, x22, [sp, #32]
  stp x23, x24, [sp, #48]
  stp x25, x26, [sp, #64]
  ldp x8, x9, [x0]
  stp x8, x9, [sp, #96]
  mov x19, x1
  mov x20, x2
  mov x21, x3
  mov x22, #1
  mov x23, #0
  mov x14, #0xcccccccccccccccc
  movk x14, #0xcccd
  mov w15, #10
  cmp x20, #1
  b.lt Ldone
Lfactor:
  ldp x24, x8, [sp, #96]
  sub x9, x8, x24
  cmp x9, #128
  b.lo Lexhausted
  add x9, x24, #128
  stp x9, x8, [sp, #80]
  mov x25, #128
  mov x26, #1
  mov x9, x24
  cmp x19, #1
  b.lt Ltable
Lline:
  add x8, x24, x25
  sub x8, x8, x9
  cmp x8, #87
  b.lt Lwiden
Lroom:
  mov x10, x26
  bl Lnumber
  mov w8, #0x7820
  movk w8, #0x20, lsl #16
  str w8, [x9], #3
  mov x10, x22
  bl Lnumber
  mov w8, #0x3d20
  movk w8, #0x20, lsl #16
  str w8, [x9], #3
  mul x10, x26, x22
  bl Lnumber
  strb w15, [x9], #1
  add x26, x26, #1
  cmp x26, x19
  b.le Lline
Ltable:
  sub x9, x9, x24
  lsr x8, x9, #1
  cmp x8, x9
  b.hs Loutside
  add x23, x23, x9
  ldrb w8, [x24, x8]
  ldr w10, [x21]
  sub w8, w8, w10
  add w8, w8, w10, lsl #5
  str x8, [x21]
  add x22, x22, #1
  cmp x22, x20
  b.le Lfactor
Ldone:
  mov x0, x23
  ldp x19, x20, [sp, #16]
  ldp x21, x22, [sp, #32]
  ldp x23, x24, [sp, #48]
  ldp x25, x26, [sp, #64]
  ldp x29, x30, [sp], #112
  ret
Lwiden:
  mov x1, x24
  sub x24, x9, x24
  add x0, sp, #80
  mov x2, x25
  lsl x25, x25, #1
  bl NAME(widen)
  add x9, x0, x24
  mov x24, x0
  mov x14, #0xcccccccccccccccc
  movk x14, #0xcccd
  mov w15, #10
  b Lroom
Lexhausted:
  bl NAME(exhausted)
Loutside:
  bl NAME(outside)
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
/* Writes rax in decimal at rdi and moves rdi behind it. The digits come
   from the last to the first, twenty units further on, and move back by a
   copy of fixed size. r8 divides by ten. Changes rax, rcx, rdx, rsi, r9
   and xmm0. */
.Lnumber:
  lea 20(%rdi), %rsi
  mov %rax, %r9
  mov %rax, %rcx
  neg %rcx
  cmovs %rax, %rcx
1:
  mov %rcx, %rax
  mul %r8
  shr $3, %rdx
  lea (%rdx,%rdx,4), %eax
  add %eax, %eax
  sub %eax, %ecx
  or $48, %ecx
  dec %rsi
  mov %cl, (%rsi)
  mov %rdx, %rcx
  test %rdx, %rdx
  jne 1b
  test %r9, %r9
  jns 2f
  dec %rsi
  movb $45, (%rsi)
2:
  movdqu (%rsi), %xmm0
  mov 16(%rsi), %eax
  movdqu %xmm0, (%rdi)
  mov %eax, 16(%rdi)
  lea 20(%rdi,%rdi), %rdi
  sub %rsi, %rdi
  ret
/* rbx units, rbp capacity, r12 i, r13 n, r14 factor, r15 length of all
   texts. The stack holds the heap of the round, the one to copy, factors
   and the hash address. rdi is where the next unit goes. */
.p2align 4
.globl NAME(run)
NAME(run):
  push %rbx
  push %rbp
  push %r12
  push %r13
  push %r14
  push %r15
  sub $56, %rsp
  mov %rdi, 16(%rsp)
  mov %rdx, 24(%rsp)
  mov %rcx, 32(%rsp)
  mov %rsi, %r13
  mov $1, %r14d
  xor %r15d, %r15d
  movabs $0xcccccccccccccccd, %r8
  test %rdx, %rdx
  jle .Ldone
.Lfactor:
  mov 16(%rsp), %rax
  mov (%rax), %rbx
  mov 8(%rax), %rcx
  mov %rcx, 8(%rsp)
  sub %rbx, %rcx
  cmp $128, %rcx
  jb .Lexhausted
  lea 128(%rbx), %rax
  mov %rax, (%rsp)
  mov $128, %ebp
  mov $1, %r12d
  mov %rbx, %rdi
  test %r13, %r13
  jle .Ltable
.Lline:
  lea (%rbx,%rbp), %rax
  sub %rdi, %rax
  cmp $87, %rax
  jl .Lwiden
.Lroom:
  mov %r12, %rax
  call .Lnumber
  movl $0x207820, (%rdi)
  add $3, %rdi
  mov %r14, %rax
  call .Lnumber
  movl $0x203d20, (%rdi)
  add $3, %rdi
  mov %r12, %rax
  imul %r14, %rax
  call .Lnumber
  movb $10, (%rdi)
  inc %rdi
  inc %r12
  cmp %r13, %r12
  jle .Lline
.Ltable:
  sub %rbx, %rdi
  mov %rdi, %rax
  shr $1, %rax
  cmp %rdi, %rax
  jae .Loutside
  add %rdi, %r15
  mov 32(%rsp), %rcx
  movzbl (%rbx,%rax), %eax
  imul $31, (%rcx), %edx
  add %edx, %eax
  mov %rax, (%rcx)
  inc %r14
  cmp 24(%rsp), %r14
  jle .Lfactor
.Ldone:
  mov %r15, %rax
  add $56, %rsp
  pop %r15
  pop %r14
  pop %r13
  pop %r12
  pop %rbp
  pop %rbx
  ret
.Lwiden:
  sub %rbx, %rdi
  mov %rdi, 40(%rsp)
  mov %rsp, %rdi
  mov %rbx, %rsi
  mov %rbp, %rdx
  add %rbp, %rbp
  call NAME(widen)
  mov %rax, %rbx
  mov 40(%rsp), %rdi
  add %rbx, %rdi
  movabs $0xcccccccccccccccd, %r8
  jmp .Lroom
.Lexhausted:
  call NAME(exhausted)
.Loutside:
  call NAME(outside)
```
