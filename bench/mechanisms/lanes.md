# Lanes and memory of C

A list of 1,024 [vectors of four numbers](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/typed_data/typed_data.dart)
is halved and gets another one added in each round (`lanes`). 4,096 bytes from
`malloc`, which a list [names](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/ffi/ffi.dart), are copied to a list
of the program (`external`), and back to memory of C (`returned`). [Copies of
other sizes](ranges.md) stay within the program.

The vector i adds i modulo 8, 1, 2 and 3. Each lane tends to twice what it gets,
and from 64 rounds on it is exactly that, since a tie between two numbers goes to
the even one. This sums to 2(3,584 + 6,144) = 19,456. Byte k is 37k + 11 modulo
256, and the last one of 4,096 is 230 in each round.

The C has the same vectors as an extension of the compiler, looks at both lengths
for each of them and at the ranges of a copy, for which it calls `memmove`.

## Native measurements

At [ed40c0b56](https://github.com/medz/dartc/commit/ed40c0b56) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `lanes 200000` | 338 M | 442 M | 0.76 | 106 ms | 72 ms | 1.47 |
| `external 10000000` | 1769 M | 1699 M | 1.04 | 593 ms | 469 ms | 1.26 |
| `returned 10000000` | 1761 M | 1708 M | 1.03 | 604 ms | 472 ms | 1.28 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 1.5 / 1.5 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 26,308 / 908 | 27,648 / 1,172 | 29,808 / 1,083 |
| File | 66,089 / 33,984 | 43,840 / 71,024 | 45,888 / 16,408 |

A step of dartc reads two vectors, multiplies, adds and writes one, and makes no
object. clang also reads both lengths and both addresses again for each vector.
A trip of dartc takes three branches and one of GCC two, since a write also asks
how many elements the list lets a program write, as a view can be unmodifiable.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `lanes 200000` | 442 M | 163 M | 0.37 | 72 ms | 45 ms | 0.62 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 908 / 968 | 1,172 / 1,236 | 1,083 / 1,150 |
| File | 33,984 / 33,992 | 71,024 / 71,048 | 16,408 / 16,392 |

The assembly compares the lengths once and takes four vectors a trip, on x64 two.

## Program and expected output

```dart program.dart
// Arguments: lanes 200000
// Arguments: external 10000000
// Arguments: returned 10000000

import 'dart:ffi';
import 'dart:typed_data';

@Native<Pointer<Uint8> Function(Size)>(symbol: 'malloc')
external Pointer<Uint8> allocate(int bytes);

int lanes(int rounds) {
  final x = Float32x4List(1024), y = Float32x4List(1024);
  for (var i = 0; i < x.length; i++) {
    x[i] = Float32x4((i & 7).toDouble(), 1, 2, 3);
  }
  final half = Float32x4.splat(0.5);
  for (var round = 0; round < rounds; round++) {
    blend(x, y, half);
  }
  var sum = Float32x4.zero();
  for (var i = 0; i < y.length; i++) {
    sum += y[i];
  }
  return (sum.x + sum.y + sum.z + sum.w).toInt();
}

void blend(Float32x4List x, Float32x4List y, Float32x4 half) {
  for (var i = 0; i < y.length; i++) {
    y[i] = y[i] * half + x[i];
  }
}

int copy(Uint8List to, Uint8List from, int rounds) {
  var total = 0;
  for (var round = 0; round < rounds; round++) {
    to.setRange(0, 4096, from);
    total += to[4095];
  }
  return total;
}

void main(List<String> args) {
  final rounds = int.parse(args[1]);
  if (args[0] == 'lanes') {
    print(lanes(rounds));
    return;
  }
  final own = Uint8List(4096), other = allocate(4096).asTypedList(4096);
  final isExternal = args[0] == 'external';
  final from = isExternal ? other : own;
  for (var i = 0; i < 4096; i++) {
    from[i] = i * 37 + 11;
  }
  print(copy(isExternal ? own : other, from, rounds));
}
```

```text stdout.lanes
19456
```

```text stdout.external
2300000000
```

```text stdout.returned
2300000000
```

## Common native caller

```c caller.c
#include "caller.h"
typedef struct Bytes { int64_t length; uint8_t *bytes; } Bytes;
extern int64_t lanes(int64_t);
extern int64_t copy(const Bytes *, const Bytes *, int64_t);
int main(int argc, char **argv) {
  int64_t rounds = input(argv[2]), total;
  if (argv[1][0] == 'l') {
    total = lanes(rounds);
  } else {
    Bytes to = {4096, malloc(4096)}, from = {4096, malloc(4096)};
    if (!to.bytes || !from.bytes) exhausted();
    for (int i = 0; i < 4096; i++) from.bytes[i] = i * 37 + 11;
    total = copy(&to, &from, rounds);
  }
  printf("%lld\n", (long long)total);
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <stdlib.h>
#include <string.h>
typedef float Lanes __attribute__((vector_size(16)));
typedef struct Vectors { int64_t length; Lanes *lanes; } Vectors;
typedef struct Bytes { int64_t length; uint8_t *bytes; } Bytes;
static Lanes *at(const Vectors *list, int64_t index) {
  if ((uint64_t)index >= (uint64_t)list->length) outside();
  return list->lanes + index;
}
HOT void blend(const Vectors *x, const Vectors *y, Lanes half) {
  for (int64_t i = 0; i < y->length; i++) *at(y, i) = *at(y, i) * half + *at(x, i);
}
static Vectors vectors(int64_t length) {
  Vectors list = {length, calloc(length, sizeof(Lanes))};
  if (!list.lanes) exhausted();
  return list;
}
int64_t lanes(int64_t rounds) {
  Vectors x = vectors(1024), y = vectors(1024);
  for (int64_t i = 0; i < x.length; i++) *at(&x, i) = (Lanes){i & 7, 1, 2, 3};
  for (int64_t round = 0; round < rounds; round++)
    blend(&x, &y, (Lanes){.5, .5, .5, .5});
  Lanes sum = {0};
  for (int64_t i = 0; i < y.length; i++) sum += *at(&y, i);
  return sum[0] + sum[1] + sum[2] + sum[3];
}
static void set_range(const Bytes *to, int64_t start, int64_t end,
                      const Bytes *from) {
  if (start < 0 || end < start || end > to->length) outside();
  if (end - start > from->length) outside();
  memmove(to->bytes + start, from->bytes, end - start);
}
int64_t copy(const Bytes *to, const Bytes *from, int64_t rounds) {
  int64_t total = 0;
  for (int64_t round = 0; round < rounds; round++) {
    set_range(to, 0, 4096, from);
    if (to->length <= 4095) outside();
    total += to->bytes[4095];
  }
  return total;
}
```

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
/* x0 is the list to add and x1 the one to halve, v0 the half. */
.globl NAME(blend)
NAME(blend):
  ldp x2, x3, [x0]
  ldp x4, x5, [x1]
  cmp x2, x4
  csel x6, x2, x4, lo
  subs x6, x6, #4
  b.lo 2f
1:
  ldp q1, q2, [x5]
  ldp q3, q4, [x5, #32]
  ldp q5, q6, [x3], #32
  ldp q7, q16, [x3], #32
  fmul v1.4s, v1.4s, v0.4s
  fmul v2.4s, v2.4s, v0.4s
  fmul v3.4s, v3.4s, v0.4s
  fmul v4.4s, v4.4s, v0.4s
  fadd v1.4s, v1.4s, v5.4s
  fadd v2.4s, v2.4s, v6.4s
  fadd v3.4s, v3.4s, v7.4s
  fadd v4.4s, v4.4s, v16.4s
  stp q1, q2, [x5], #32
  stp q3, q4, [x5], #32
  subs x6, x6, #4
  b.hs 1b
2:
  adds x6, x6, #4
  b.eq 4f
3:
  ldr q1, [x5]
  ldr q5, [x3], #16
  fmul v1.4s, v1.4s, v0.4s
  fadd v1.4s, v1.4s, v5.4s
  str q1, [x5], #16
  subs x6, x6, #1
  b.ne 3b
4:
  cmp x2, x4
  b.lo 5f
  ret
5:
  stp x29, x30, [sp, #-16]!
  bl NAME(outside)
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
/* rdi is the list to add and rsi the one to halve, xmm0 the half. */
.globl NAME(blend)
NAME(blend):
  mov (%rdi), %rax
  mov 8(%rdi), %rcx
  mov (%rsi), %rdx
  mov 8(%rsi), %r8
  mov %rax, %r9
  cmp %rdx, %rax
  cmova %rdx, %r9
  xor %r10d, %r10d
  sub $2, %r9
  jb 2f
.p2align 4
1:
  movups (%r8,%r10), %xmm1
  movups 16(%r8,%r10), %xmm2
  movups (%rcx,%r10), %xmm3
  movups 16(%rcx,%r10), %xmm4
  mulps %xmm0, %xmm1
  mulps %xmm0, %xmm2
  addps %xmm3, %xmm1
  addps %xmm4, %xmm2
  movups %xmm1, (%r8,%r10)
  movups %xmm2, 16(%r8,%r10)
  add $32, %r10
  sub $2, %r9
  jae 1b
2:
  add $2, %r9
  je 3f
  movups (%r8,%r10), %xmm1
  movups (%rcx,%r10), %xmm3
  mulps %xmm0, %xmm1
  addps %xmm3, %xmm1
  movups %xmm1, (%r8,%r10)
3:
  cmp %rdx, %rax
  jb 4f
  ret
4:
  push %rbp
  call NAME(outside)
```
