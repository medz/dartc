# Short-lived lists

This is a complete program beside the [list workload](programs/lists.dart). Repeating the same
work 40,000 times makes process launch a smaller fraction of the run.
Each round builds a list of 1,000 three-word nodes and follows the links
from 1,000 back to 1. Print the accumulated sum once.

The controls obtain a private region once and reuse it after the last read
of each list. The list and its fields never escape the round. This gives
a reference cost for this lifetime, with no requirement for old objects,
cross-call roots in a collector or write barriers to a retained list.
It does not measure the cost of a general heap. Inspect the generated code
and check that both construction and traversal remain.

Run `dart run bench/compare.dart --references HEAD^ bench/lists.md` with
the current `build/dartc`. See [native references](README.md#native-references)
for the measurement protocol.

## Native measurements

At [11ccff41](https://github.com/medz/dartc/commit/11ccff41) on an Apple M3
Max, with Linux in a virtual machine there. The time is that of the processor:
the median of 21 runs on macOS and the least of 7 on Linux.

| Host | dartc | C | Assembly | Text bytes (dartc / C / assembly) |
| --- | ---: | ---: | ---: | ---: |
| macOS ARM64 | 22.6 ms | 25.1 ms | 26.1 ms | 736 / 444 / 192 |
| Linux ARM64 | 21 ms | 24 ms | 24 ms | |

All take 1.5 MB on macOS. dartc builds each list in one loop in a region that
the round gives back, as the controls do, and checks the limit. Its text holds
`print`, for which the controls call the C library. No collection takes place,
so this tells nothing about the collector, which
[objects that stay](mechanisms/retained.md) measure. Linux x64 has not been
measured again since the lists have such a region.

## Short lists for C

[`list_sum`](../test/library/steps.dart) builds a list each time C calls it. Its
nodes could lie in the frame of the call while there are few, which needs no
export lock, no test of the limit and no rewind. This was written by hand and
handed longer lists to what dartc emits:

```asm
_frame_sum:
  cmp x0, #128
  b.ls 5f
  b _list_sum
5:
  mov x1, #0
  cbz x0, 4f
  mov x4, sp
  sub sp, sp, x0, lsl #4
  mov x3, sp
  mov x2, #1
1: stp x2, x1, [x3]
  mov x1, x3
  add x3, x3, #16
  cmp x2, x0
  add x2, x2, #1
  b.ne 1b
  mov x5, x1
  mov x1, #0
2: ldp x6, x5, [x5]
  add x1, x1, x6
  cbnz x5, 2b
  mov sp, x4
4: mov x0, x1
  ret
```

The least of nine runs on the M3 Max with macOS 27.3, in ms for 4,000,000 calls,
400,000 from 100 nodes on. C takes its nodes from a static array under a mutex.

| Nodes | dartc | In the frame | C |
| ---: | ---: | ---: | ---: |
| 0 | 19.7 | 5.5 | 19.3 |
| 1 | 21.2 | 5.6 | 19.5 |
| 3 | 28.1 | 15.3 | 24.7 |
| 5 | 32.5 | 19.8 | 29.0 |
| 10 | 40.1 | 30.5 | 39.9 |
| 100 | 23.8 | 55.5 | 48.5 |
| 1000 | 205.4 | 200.4 | 545.6 |

The frame needs 92 bytes beside the 316 that the export has. Neither loop can
serve both ways without a test of its own, and the count, the frame and its
release alone are more than nothing. It wins 3.5 to 4 ns up to one node and 2.4 ns
for ten, all of it from the lock, and loses at 100 without the predicted walk,
which takes more bytes. **Decision:** short lists stay in the heap, as speed may
not grow programs. From ten nodes on dartc is at the level of C or faster. Below
that it is 0.4 to 0.9 ns a call behind.

## Program and expected output

```dart program.dart
final class Node(final int value, final Node? next);

Node? build(int n) => n == 0 ? null : Node(n, build(n - 1));

int sum(Node? list) => list == null ? 0 : list.value + sum(list.next);

int repeat(int times, int n) =>
    times == 0 ? 0 : sum(build(n)) + repeat(times - 1, n);

void main() {
  print(repeat(40000, 1000));
}
```

```text stdout
20020000000
```

## Common native caller

```c caller.c
#include <stdint.h>
#include <stdio.h>
#include <sys/mman.h>
typedef struct Node { uintptr_t tag; int64_t value; struct Node *next; } Node;
extern int64_t sum_lists(Node *, int64_t, int64_t);
int main(void) {
  Node *storage = mmap(NULL, 1000 * sizeof(Node), PROT_READ | PROT_WRITE,
    MAP_ANON | MAP_PRIVATE, -1, 0);
  if (storage == MAP_FAILED) return 1;
  printf("%lld\n", (long long)sum_lists(storage, 1000, 40000));
  return 0;
}
```

## C

```c kernel.c
#include <stdint.h>
typedef struct Node { uintptr_t tag; int64_t value; struct Node *next; } Node;
int64_t sum_lists(Node *storage, int64_t length, int64_t runs) {
  int64_t total = 0;
  for (int64_t round = 0; round < runs; ++round) {
    Node *head = 0;
    for (int64_t i = 0; i < length; ++i) {
      storage[i] = (Node){1, i+1, head};
      head = &storage[i];
    }
    for (Node *n = head; n; n = n->next) total += n->value;
  }
  return total;
}
```

## AArch64

```asm arm64.S
.text
.p2align 2
#ifdef __APPLE__
.globl _sum_lists
_sum_lists:
#else
.globl sum_lists
sum_lists:
#endif
    mov x3, x0
    mov x0, #0
    cmp x1, #0
    b.le Ldone
    cmp x2, #0
    b.le Ldone
    mov x7, #1
Lround:
    mov x4, x3
    mov x5, #0
    mov x6, #0
Lbuild:
    add x5, x5, #1
    str x7, [x4]
    stp x5, x6, [x4, #8]
    mov x6, x4
    add x4, x4, #24
    cmp x5, x1
    b.lt Lbuild
Lsum:
    ldp x8, x6, [x6, #8]
    add x0, x0, x8
    cbnz x6, Lsum
    subs x2, x2, #1
    b.ne Lround
Ldone:
    ret
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
```

## System V AMD64

```asm x64.S
.text
.p2align 4
.globl sum_lists
sum_lists:
    xor %eax, %eax
    test %rsi, %rsi
    jle .Ldone
    test %rdx, %rdx
    jle .Ldone
.Lround:
    mov %rdi, %r8
    xor %ecx, %ecx
    xor %r9d, %r9d
.Lbuild:
    inc %rcx
    movq $1, (%r8)
    mov %rcx, 8(%r8)
    mov %r9, 16(%r8)
    mov %r8, %r9
    add $24, %r8
    cmp %rsi, %rcx
    jl .Lbuild
.Lsum:
    add 8(%r9), %rax
    mov 16(%r9), %r9
    test %r9, %r9
    jne .Lsum
    dec %rdx
    jne .Lround
.Ldone:
    ret
.section .note.GNU-stack,"",@progbits
```
