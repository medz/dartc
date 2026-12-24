# Copies between typed lists

[`setRange`](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/list.dart#L791-L817) copies 1 to 64 bytes
or a mebibyte from one `Uint8List` to another, each time from and to another
offset below 64, and the last byte is read back. In one more program both are
the same list (`overlap`), and the ranges of 64 bytes are eight apart.

Byte k of the source is k modulo 256. The last one of a copy of s bytes is
offset + s - 1 for up to 64, which sums to 2,016 + 64(s - 1) over all
offsets. A mebibyte gives the offset less one, or 255, which sums to 2,208. All
bytes of the one list are 7.

The C checks both ranges and calls `memmove`. Its lists also have an offset and
can be read-only, as any `Uint8List` can be a view.

## Native measurements

At [8b49ad179](https://github.com/medz/dartc/commit/8b49ad179) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `1 64000000` | 459 M | 455 M | 1.01 | 132 ms | 150 ms | 0.88 |
| `7 64000000` | 1018 M | 1016 M | 1.00 | 114 ms | 137 ms | 0.84 |
| `8 64000000` | 518 M | 518 M | 1.00 | 105 ms | 114 ms | 0.92 |
| `16 64000000` | 710 M | 710 M | 1.00 | 107 ms | 114 ms | 0.94 |
| `32 64000000` | 838 M | 838 M | 1.00 | 115 ms | 121 ms | 0.95 |
| `64 64000000` | 533 M | 541 M | 0.99 | 121 ms | 123 ms | 0.99 |
| `1048576 6400` | 339 M | 338 M | 1.00 | 158 ms | 170 ms | 0.93 |
| `overlap 64000000` | 783 M | 792 M | 0.99 | 319 ms | 313 ms | 1.02 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 1.5 / 1.5 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 22,292 / 984 | 23,648 / 1,356 | 25,072 / 1,219 |
| File | 66,057 / 33,936 | 37,008 / 71,032 | 37,576 / 16,392 |

The C calls `memmove`. The closed Linux program has a copy of its own. On macOS
dartc calls the same `memmove`, and its checks before it take as long as those
of the C.

### Assembly

This compares the C and the assembly as they ran at
[d002c665c](https://github.com/medz/dartc/commit/d002c665c). Neither has changed since.

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `1 64000000` | 458 M | 399 M | 0.87 | 149 ms | 117 ms | 0.78 |
| `7 64000000` | 1018 M | 354 M | 0.35 | 135 ms | 102 ms | 0.76 |
| `8 64000000` | 520 M | 346 M | 0.67 | 120 ms | 108 ms | 0.90 |
| `16 64000000` | 712 M | 365 M | 0.51 | 116 ms | 102 ms | 0.88 |
| `32 64000000` | 840 M | 364 M | 0.43 | 111 ms | 102 ms | 0.92 |
| `64 64000000` | 544 M | 394 M | 0.72 | 117 ms | 115 ms | 0.98 |
| `1048576 6400` | 339 M | 342 M | 1.01 | 168 ms | 168 ms | 1.00 |
| `overlap 64000000` | 791 M | 589 M | 0.74 | 309 ms | 315 ms | 1.02 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 984 / 1,140 | 1,356 / 1,364 | 1,219 / 1,241 |
| File | 33,944 / 33,944 | 70,984 / 71,144 | 16,392 / 16,360 |

The assembly copies up to 64 bytes in place with two or four loads that may
overlap, all before the first store. The C pays for a call and for the choice of
the size in `memmove`. Longer copies are that call in both.

## Program and expected output

```dart program.dart
// Arguments: 1 64000000
// Arguments: 7 64000000
// Arguments: 8 64000000
// Arguments: 16 64000000
// Arguments: 32 64000000
// Arguments: 64 64000000
// Arguments: 1048576 6400
// Arguments: overlap 64000000

import 'dart:typed_data';

int copy(Uint8List to, Uint8List from, int size, int shift, int n) {
  var total = 0;
  for (var i = 0; i < n; i++) {
    final start = i * 5 & 63, at = shift + (shift == 0 ? i & 63 : start);
    to.setRange(at, at + size, from, start);
    total += to[at + size - 1];
  }
  return total;
}

void main(List<String> args) {
  final n = int.parse(args[1]);
  if (args[0] == 'overlap') {
    final bytes = Uint8List(256)..fillRange(0, 256, 7);
    print(copy(bytes, bytes, 64, 8, n));
    return;
  }
  final size = int.parse(args[0]);
  final from = Uint8List(size + 64);
  for (var i = 0; i < from.length; i++) {
    from[i] = i;
  }
  print(copy(Uint8List(size + 64), from, size, 0, n));
}
```

```text stdout.1
2016000000
```

```text stdout.7
2400000000
```

```text stdout.8
2464000000
```

```text stdout.16
2976000000
```

```text stdout.32
4000000000
```

```text stdout.64
6048000000
```

```text stdout.1048576
220800
```

```text stdout.overlap
448000000
```

## Common native caller

```c caller.c
#include "caller.h"
typedef struct Bytes {
  int64_t length, writable, offset;
  uint8_t *bytes;
} Bytes;
extern int64_t copy(const Bytes *, const Bytes *, int64_t, int64_t, int64_t);
static Bytes bytes(Heap *heap, int64_t length) {
  Bytes list = {length, length, 0, take(heap, length)};
  memset(list.bytes, 0, length);
  return list;
}
int main(int argc, char **argv) {
  Heap heap = reserve();
  int64_t n = input(argv[2]), total;
  if (argv[1][0] == 'o') {
    Bytes list = bytes(&heap, 256);
    memset(list.bytes, 7, 256);
    total = copy(&list, &list, 64, 8, n);
  } else {
    int64_t size = input(argv[1]);
    Bytes from = bytes(&heap, size + 64), to = bytes(&heap, size + 64);
    for (int64_t i = 0; i < from.length; i++) from.bytes[i] = i;
    total = copy(&to, &from, size, 0, n);
  }
  printf("%lld\n", (long long)total);
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <string.h>
typedef struct Bytes {
  int64_t length, writable, offset;
  uint8_t *bytes;
} Bytes;
static void set_range(const Bytes *to, int64_t start, int64_t end,
                      const Bytes *from, int64_t skip) {
  if (to->writable < 0) outside();
  if (start < 0 || end < start || end > to->length) outside();
  if (skip < 0 || end - start > from->length - skip) outside();
  memmove(to->bytes + to->offset + start, from->bytes + from->offset + skip,
          end - start);
}
int64_t copy(const Bytes *to, const Bytes *from, int64_t size, int64_t shift,
             int64_t n) {
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++) {
    int64_t start = i * 5 & 63, at = shift + (shift == 0 ? i & 63 : start);
    set_range(to, at, at + size, from, start);
    int64_t last = at + size - 1;
    if ((uint64_t)last >= (uint64_t)to->length) outside();
    total += to->bytes[to->offset + last];
  }
  return total;
}
```

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
Loutside:
  bl NAME(outside)
/* x19 is the list written and x20 the one read, x21 the size, x22 the shift,
   x23 the rounds left, x24 the round, x25 five times that and x26 the sum. */
.globl NAME(copy)
NAME(copy):
  stp x29, x30, [sp, #-96]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  stp x21, x22, [sp, #32]
  stp x23, x24, [sp, #48]
  stp x25, x26, [sp, #64]
  str x27, [sp, #80]
  mov x19, x0
  mov x20, x1
  mov x21, x2
  mov x22, x3
  mov x24, #0
  mov x25, #0
  mov x26, #0
  subs x23, x4, #0
  b.le Ldone
Lround:
  and x8, x25, #63
  and x9, x24, #63
  cmp x22, #0
  csel x9, x9, x8, eq
  adds x9, x9, x22
  ldp x10, x11, [x19]
  b.mi Loutside
  tbnz x11, #63, Loutside
  adds x27, x9, x21
  b.vs Loutside
  cmp x27, x9
  ccmp x27, x10, #0, ge
  b.gt Loutside
  ldr x10, [x20]
  sub x10, x10, x8
  cmp x21, x10
  b.gt Loutside
  ldp x10, x11, [x19, #16]
  add x10, x10, x11
  ldp x12, x13, [x20, #16]
  add x12, x12, x13
  add x0, x10, x9
  add x1, x12, x8
  cmp x21, #16
  b.lo Lshort
  cmp x21, #64
  b.hi Llong
/* Both ends are read before either is written, so the lists may be one. */
  add x2, x1, x21
  add x3, x0, x21
  ldr q0, [x1]
  ldur q1, [x2, #-16]
  cmp x21, #32
  b.ls 1f
  ldr q2, [x1, #16]
  ldur q3, [x2, #-32]
  str q2, [x0, #16]
  stur q3, [x3, #-32]
1:
  str q0, [x0]
  stur q1, [x3, #-16]
Lcopied:
  ldr x10, [x19]
  sub x8, x27, #1
  cmp x8, x10
  b.hs Loutside
  ldp x10, x11, [x19, #16]
  add x10, x10, x11
  ldrb w8, [x10, x8]
  add x26, x26, x8
  add x24, x24, #1
  add x25, x25, #5
  subs x23, x23, #1
  b.ne Lround
Ldone:
  mov x0, x26
  ldr x27, [sp, #80]
  ldp x25, x26, [sp, #64]
  ldp x23, x24, [sp, #48]
  ldp x21, x22, [sp, #32]
  ldp x19, x20, [sp, #16]
  ldp x29, x30, [sp], #96
  ret
Lshort:
  tbz x21, #3, 2f
  add x2, x1, x21
  add x3, x0, x21
  ldr x4, [x1]
  ldur x5, [x2, #-8]
  str x4, [x0]
  stur x5, [x3, #-8]
  b Lcopied
2:
  tbz x21, #2, 3f
  add x2, x1, x21
  add x3, x0, x21
  ldr w4, [x1]
  ldur w5, [x2, #-4]
  str w4, [x0]
  stur w5, [x3, #-4]
  b Lcopied
3:
  cbz x21, Lcopied
  lsr x2, x21, #1
  sub x3, x21, #1
  ldrb w4, [x1]
  ldrb w5, [x1, x2]
  ldrb w6, [x1, x3]
  strb w4, [x0]
  strb w5, [x0, x2]
  strb w6, [x0, x3]
  b Lcopied
Llong:
  mov x2, x21
  bl NAME(memmove)
  b Lcopied
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
/* rbx is the list written and rbp the one read, r12 the size, r13 the shift,
   r14 the round and r15 the sum. The stack has the rounds and the end of the
   range. */
.globl NAME(copy)
NAME(copy):
  push %rbx
  push %rbp
  push %r12
  push %r13
  push %r14
  push %r15
  sub $24, %rsp
  mov %rdi, %rbx
  mov %rsi, %rbp
  mov %rdx, %r12
  mov %rcx, %r13
  xor %r14d, %r14d
  xor %r15d, %r15d
  mov %r8, (%rsp)
  test %r8, %r8
  jle .Ldone
.p2align 4
.Lround:
  lea (%r14,%r14,4), %esi
  and $63, %esi
  mov %r14d, %edi
  and $63, %edi
  test %r13, %r13
  cmovne %esi, %edi
  add %r13, %rdi
  js .Loutside
  cmpq $0, 8(%rbx)
  jl .Loutside
  mov %rdi, %rax
  add %r12, %rax
  jo .Loutside
  cmp %rdi, %rax
  jl .Loutside
  cmp (%rbx), %rax
  jg .Loutside
  mov (%rbp), %rdx
  sub %rsi, %rdx
  cmp %rdx, %r12
  jg .Loutside
  mov %rax, 8(%rsp)
  add 16(%rbx), %rdi
  add 24(%rbx), %rdi
  add 16(%rbp), %rsi
  add 24(%rbp), %rsi
  cmp $16, %r12
  jb .Lshort
  cmp $64, %r12
  ja .Llong
/* Both ends are read before either is written, so the lists may be one. */
  movups (%rsi), %xmm0
  movups -16(%rsi,%r12), %xmm1
  cmp $32, %r12
  jbe 1f
  movups 16(%rsi), %xmm2
  movups -32(%rsi,%r12), %xmm3
  movups %xmm2, 16(%rdi)
  movups %xmm3, -32(%rdi,%r12)
1:
  movups %xmm0, (%rdi)
  movups %xmm1, -16(%rdi,%r12)
.Lcopied:
  mov 8(%rsp), %rax
  dec %rax
  cmp (%rbx), %rax
  jae .Loutside
  add 16(%rbx), %rax
  add 24(%rbx), %rax
  movzbl (%rax), %eax
  add %rax, %r15
  inc %r14
  cmp (%rsp), %r14
  jne .Lround
.Ldone:
  mov %r15, %rax
  add $24, %rsp
  pop %r15
  pop %r14
  pop %r13
  pop %r12
  pop %rbp
  pop %rbx
  ret
.p2align 4
.Lshort:
  cmp $8, %r12
  jb 2f
  mov (%rsi), %rax
  mov -8(%rsi,%r12), %rdx
  mov %rax, (%rdi)
  mov %rdx, -8(%rdi,%r12)
  jmp .Lcopied
2:
  cmp $4, %r12
  jb 3f
  mov (%rsi), %eax
  mov -4(%rsi,%r12), %edx
  mov %eax, (%rdi)
  mov %edx, -4(%rdi,%r12)
  jmp .Lcopied
3:
  test %r12, %r12
  je .Lcopied
  mov %r12, %r8
  shr $1, %r8
  movzbl (%rsi), %eax
  movzbl (%rsi,%r8), %edx
  movzbl -1(%rsi,%r12), %ecx
  mov %al, (%rdi)
  mov %dl, (%rdi,%r8)
  mov %cl, -1(%rdi,%r12)
  jmp .Lcopied
.Llong:
  mov %r12, %rdx
  call memmove@PLT
  jmp .Lcopied
.Loutside:
  call outside
```
