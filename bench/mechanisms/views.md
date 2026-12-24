# Views, copies and external bytes

A list of 4,096 bytes is read through [a view from its second byte
on](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/typed_data/typed_data.dart#L925-L941) (`view`), as
1,023 big-endian words from there (`words`) and in memory that `malloc` gave
(`external`). `Uint8List.fromList` makes a new list of 64 bytes out of a list of
integers (`collect`), whose first and last are read.

Byte k is 37k + 11 modulo 256. The bytes add up to 522,240, and to 522,229
without the first. Python added up the words with `struct.unpack_from('>I')`.
The integers 64 and 1 at the ends give 65 for each new list.

The C keeps the check of each index. It gives a new list back to `malloc`.

## Native measurements

At [31c99ba68](https://github.com/medz/dartc/commit/31c99ba68) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `view 40000` | 18.6 M | 37.7 M | 0.49 | 3.9 ms | 47.8 ms | 0.08 |
| `words 100000` | 29.5 M | 133 M | 0.22 | 8.4 ms | 26.0 ms | 0.32 |
| `external 40000` | 18.9 M | 37.9 M | 0.50 | 3.7 ms | 48.2 ms | 0.08 |
| `collect 10000000` | 983 M | 1312 M | 0.75 | 275 ms | 251 ms | 1.09 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.2 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 23,732 / 1,580 | 25,088 / 1,792 | 26,544 / 1,800 |
| File | 66,089 / 34,080 | 39,744 / 71,024 | 41,000 / 16,376 |

dartc adds up bytes with `UADDLV`, one instruction for sixteen, and C widens them
in steps. The assembly below does what dartc does. `words` reads numbers whose bytes
are in the other order, and dartc turns four of them at once.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `view 40000` | 36.7 M | 13.7 M | 0.37 | 47.9 ms | 2.78 ms | 0.06 |
| `words 100000` | 132 M | 31.7 M | 0.24 | 21.4 ms | 7.90 ms | 0.37 |
| `external 40000` | 36.7 M | 11.5 M | 0.31 | 48.1 ms | 2.08 ms | 0.04 |
| `collect 10000000` | 1317 M | 728 M | 0.55 | 252 ms | 99.1 ms | 0.39 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 1,580 / 1,264 | 1,792 / 1,704 | 1,800 / 1,944 |
| File | 34,072 / 34,104 | 71,032 / 71,056 | 16,384 / 16,376 |

The assembly replaces the loops and shares the rest. It adds up bytes with
`UADDLP` and `UADALP`, or `PSADBW` on x64, which add neighbors at once, and
turns the bytes of four words with one instruction. The indices are below the
length that bounds the loop. `collect` narrows its integers with vectors.

## Program and expected output

```dart program.dart
// Arguments: view 40000
// Arguments: words 100000
// Arguments: external 40000
// Arguments: collect 10000000

import 'dart:ffi';
import 'dart:typed_data';

@Native<Pointer<Uint8> Function(Size)>(symbol: 'malloc')
external Pointer<Uint8> allocate(int bytes);

int sum(Uint8List bytes) {
  var total = 0;
  for (var i = 0; i < bytes.length; i++) {
    total += bytes[i];
  }
  return total;
}

int words(ByteData data) {
  var total = 0;
  for (var at = 0; at + 4 <= data.lengthInBytes; at += 4) {
    total += data.getUint32(at);
  }
  return total;
}

int collect(List<int> values) {
  final bytes = Uint8List.fromList(values);
  return bytes[0] + bytes[bytes.length - 1];
}

void fill(Uint8List bytes) {
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = i * 37 + 11;
  }
}

void main(List<String> args) {
  final kind = args[0], rounds = int.parse(args[1]);
  final all = kind == 'external'
      ? allocate(4096).asTypedList(4096)
      : Uint8List(4096);
  fill(all);
  final view = Uint8List.sublistView(all, 1);
  final data = ByteData.sublistView(view);
  final values = [for (var i = 0; i < 64; i++) 64 - i];
  var total = 0;
  for (var round = 0; round < rounds; round++) {
    total += switch (kind) {
      'view' => sum(view),
      'words' => words(data),
      'external' => sum(all),
      _ => collect(values),
    };
  }
  print(total);
}
```

```text stdout.view
20889160000
```

```text stdout.words
217059007640500000
```

```text stdout.external
20889600000
```

```text stdout.collect
650000000
```

## Common native caller

```c caller.c
#include "caller.h"
typedef struct Bytes { int64_t length; uint8_t *bytes; } Bytes;
extern int64_t run(Bytes, const int64_t *, int64_t, char);
int main(int argc, char **argv) {
  Bytes all = {4096, malloc(4096)};
  int64_t values[64];
  if (!all.bytes) exhausted();
  for (int i = 0; i < 4096; i++) all.bytes[i] = i * 37 + 11;
  for (int i = 0; i < 64; i++) values[i] = 64 - i;
  printf("%lld\n", (long long)run(all, values, input(argv[2]), argv[1][0]));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <stdlib.h>
#include <string.h>
typedef struct Bytes { int64_t length; uint8_t *bytes; } Bytes;
static uint8_t at(const Bytes *list, int64_t index) {
  if ((uint64_t)index >= (uint64_t)list->length) outside();
  return list->bytes[index];
}
HOT int64_t sum(const Bytes *list) {
  int64_t total = 0;
  for (int64_t i = 0; i < list->length; i++) total += at(list, i);
  return total;
}
HOT int64_t words(const Bytes *list) {
  int64_t total = 0;
  for (int64_t at = 0; at + 4 <= list->length; at += 4) {
    uint32_t word;
    memcpy(&word, list->bytes + at, 4);
    total += __builtin_bswap32(word);
  }
  return total;
}
HOT int64_t collect(
    const int64_t *values, int64_t count) {
  Bytes *list = malloc(sizeof(Bytes) + count);
  if (!list) exhausted();
  *list = (Bytes){count, (uint8_t *)(list + 1)};
  for (int64_t i = 0; i < count; i++) list->bytes[i] = values[i];
  int64_t result = at(list, 0) + at(list, count - 1);
  free(list);
  return result;
}
int64_t run(Bytes all, const int64_t *values, int64_t rounds, char kind) {
  Bytes view = {all.length - 1, all.bytes + 1};
  int64_t total = 0;
  for (int64_t round = 0; round < rounds; round++)
    total += kind == 'v' ? sum(&view) : kind == 'w' ? words(&view)
        : kind == 'e' ? sum(&all) : collect(values, 64);
  return total;
}
```

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
.globl NAME(sum)
NAME(sum):
  ldp x8, x9, [x0]
  mov x0, #0
  movi v0.2d, #0
  movi v1.2d, #0
  movi v2.2d, #0
  movi v3.2d, #0
  subs x8, x8, #64
  b.lt 2f
1:
  ldp q4, q5, [x9], #32
  ldp q6, q7, [x9], #32
  uaddlp v4.8h, v4.16b
  uaddlp v6.8h, v6.16b
  uadalp v4.8h, v5.16b
  uadalp v6.8h, v7.16b
  uaddlp v4.4s, v4.8h
  uaddlp v6.4s, v6.8h
  uadalp v0.2d, v4.4s
  uadalp v1.2d, v6.4s
  subs x8, x8, #64
  b.ge 1b
  add v0.2d, v0.2d, v1.2d
  addp d0, v0.2d
  fmov x0, d0
2:
  adds x8, x8, #64
  b.le 4f
3:
  ldrb w10, [x9], #1
  add x0, x0, x10
  subs x8, x8, #1
  b.ne 3b
4:
  ret
.globl NAME(words)
NAME(words):
  ldp x8, x9, [x0]
  mov x0, #0
  movi v0.2d, #0
  movi v1.2d, #0
  subs x8, x8, #32
  b.lt 2f
1:
  ldp q4, q5, [x9], #32
  rev32 v4.16b, v4.16b
  rev32 v5.16b, v5.16b
  uadalp v0.2d, v4.4s
  uadalp v1.2d, v5.4s
  subs x8, x8, #32
  b.ge 1b
  add v0.2d, v0.2d, v1.2d
  addp d0, v0.2d
  fmov x0, d0
2:
  adds x8, x8, #28
  b.lt 4f
3:
  ldr w10, [x9], #4
  rev w10, w10
  add x0, x0, x10
  subs x8, x8, #4
  b.ge 3b
4:
  ret
Loutside:
  bl NAME(outside)
Lexhausted:
  bl NAME(exhausted)
.globl NAME(collect)
NAME(collect):
  stp x29, x30, [sp, #-32]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  mov x19, x0
  mov x20, x1
  add x0, x1, #16
  bl NAME(malloc)
  cbz x0, Lexhausted
  add x9, x0, #16
  stp x20, x9, [x0]
  subs x8, x20, #16
  b.lt 2f
1:
  ldp q0, q1, [x19], #32
  ldp q2, q3, [x19], #32
  ldp q4, q5, [x19], #32
  ldp q6, q7, [x19], #32
  uzp1 v0.4s, v0.4s, v1.4s
  uzp1 v2.4s, v2.4s, v3.4s
  uzp1 v4.4s, v4.4s, v5.4s
  uzp1 v6.4s, v6.4s, v7.4s
  uzp1 v0.8h, v0.8h, v2.8h
  uzp1 v4.8h, v4.8h, v6.8h
  uzp1 v0.16b, v0.16b, v4.16b
  str q0, [x9], #16
  subs x8, x8, #16
  b.ge 1b
2:
  adds x8, x8, #16
  b.le 4f
3:
  ldr x10, [x19], #8
  strb w10, [x9], #1
  subs x8, x8, #1
  b.ne 3b
4:
  ldp x8, x9, [x0]
  cbz x8, Loutside
  add x10, x9, x8
  ldrb w19, [x9]
  ldurb w20, [x10, #-1]
  bl NAME(free)
  add x0, x19, x20
  ldp x19, x20, [sp, #16]
  ldp x29, x30, [sp], #32
  ret
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
.globl NAME(sum)
NAME(sum):
  mov (%rdi), %rcx
  mov 8(%rdi), %rsi
  xor %eax, %eax
  pxor %xmm0, %xmm0
  pxor %xmm1, %xmm1
  pxor %xmm4, %xmm4
  sub $32, %rcx
  jl 2f
.p2align 4
1:
  movdqu (%rsi), %xmm2
  movdqu 16(%rsi), %xmm3
  psadbw %xmm4, %xmm2
  psadbw %xmm4, %xmm3
  paddq %xmm2, %xmm0
  paddq %xmm3, %xmm1
  add $32, %rsi
  sub $32, %rcx
  jge 1b
  paddq %xmm1, %xmm0
  movq %xmm0, %rax
  psrldq $8, %xmm0
  movq %xmm0, %rdx
  add %rdx, %rax
2:
  add $32, %rcx
  jle 4f
3:
  movzbl (%rsi), %edx
  add %rdx, %rax
  inc %rsi
  dec %rcx
  jne 3b
4:
  ret
.p2align 4
.globl NAME(words)
NAME(words):
  mov (%rdi), %rcx
  mov 8(%rdi), %rsi
  xor %eax, %eax
  sub $8, %rcx
  jl 2f
.p2align 4
1:
  mov (%rsi), %rdx
  bswap %rdx
  mov %edx, %edi
  shr $32, %rdx
  add %rdi, %rax
  add %rdx, %rax
  add $8, %rsi
  sub $8, %rcx
  jge 1b
2:
  add $4, %rcx
  jl 3f
  mov (%rsi), %edx
  bswap %edx
  add %rdx, %rax
3:
  ret
.p2align 4
.globl NAME(collect)
NAME(collect):
  push %rbx
  push %rbp
  sub $8, %rsp
  mov %rdi, %rbx
  mov %rsi, %rbp
  lea 16(%rsi), %rdi
  call malloc@PLT
  test %rax, %rax
  je .Lexhausted
  lea 16(%rax), %rdi
  mov %rbp, (%rax)
  mov %rdi, 8(%rax)
  pcmpeqd %xmm4, %xmm4
  psrlq $56, %xmm4
  sub $8, %rbp
  jl 2f
.p2align 4
1:
  movdqu (%rbx), %xmm0
  movdqu 16(%rbx), %xmm1
  movdqu 32(%rbx), %xmm2
  movdqu 48(%rbx), %xmm3
  pand %xmm4, %xmm0
  pand %xmm4, %xmm1
  pand %xmm4, %xmm2
  pand %xmm4, %xmm3
  packssdw %xmm1, %xmm0
  packssdw %xmm3, %xmm2
  packssdw %xmm2, %xmm0
  packuswb %xmm0, %xmm0
  movq %xmm0, (%rdi)
  add $64, %rbx
  add $8, %rdi
  sub $8, %rbp
  jge 1b
2:
  add $8, %rbp
  jle 4f
3:
  mov (%rbx), %rdx
  mov %dl, (%rdi)
  add $8, %rbx
  inc %rdi
  dec %rbp
  jne 3b
4:
  mov (%rax), %rcx
  mov 8(%rax), %rdx
  test %rcx, %rcx
  je .Loutside
  movzbl (%rdx), %ebx
  movzbl -1(%rdx,%rcx), %ebp
  mov %rax, %rdi
  call free@PLT
  lea (%rbx,%rbp), %rax
  add $8, %rsp
  pop %rbp
  pop %rbx
  ret
.Loutside:
  call outside
.Lexhausted:
  call exhausted
```
