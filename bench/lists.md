# Short-lived lists

This is a complete program control for [#285](https://github.com/medz/dartc/issues/285)
and the existing [list workload](programs/lists.dart). Repeating the same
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
for the measurement protocol and [#285](https://github.com/medz/dartc/issues/285)
for results.

## Native measurements

On [56260b61](https://github.com/medz/dartc/commit/56260b61c1d95ea0dbd809bfc5f1bd3f52e6678b),
both default and strict executables reported SSA on all three native hosts.
All outputs matched. The strict executable took longer than the C program
on each host. Each time is the median of 11 launches. Compare within a row.
The job links include the control run, spread, toolchain and peak RSS.

**Allocation differs.** The C and assembly programs request 24,000 bytes once
and reuse 1,000 slots each round. In all three SSA images, `build` allocates
a [temporary holder](https://github.com/medz/dartc/blob/56260b61c1d95ea0dbd809bfc5f1bd3f52e6678b/pub/dartc_optimize/lib/src/constructions.dart#L3-L11)
and 1,000 nodes, checking the allocation limit each time. After `sum`,
`repeat` [restores the region](https://github.com/medz/dartc/blob/56260b61c1d95ea0dbd809bfc5f1bd3f52e6678b/pub/dartc_lowering/lib/src/regions.dart#L118-L151)
using the collection count. The controls know the capacity in advance
and omit both checks. To inspect these operations, compile with `--symbols`
and look for `build` and `repeat` in `llvm-objdump -d` output.

| Host | Strict SSA | C | Assembly | Extra elapsed time vs C | Text bytes (SSA / C / assembly) |
| --- | ---: | ---: | ---: | ---: | ---: |
| [macos-arm64](https://github.com/medz/dartc/actions/runs/49111393911/job/151071756701) | 113.83 ms | 31.25 ms | 31.57 ms | +264.3% | 2436 / 444 / 192 |
| [linux-arm64](https://github.com/medz/dartc/actions/runs/49111393911/job/151071757048) | 163.59 ms | 101.52 ms | 84.58 ms | +61.1% | 2604 / 744 / 484 |
| [linux-x64](https://github.com/medz/dartc/actions/runs/49111393911/job/151071757016) | 139.16 ms | 95.76 ms | 96.16 ms | +45.3% | 3576 / 656 / 405 |

The percentages compare whole processes, including startup and the
different allocation strategies. They cannot isolate the cost of code
generation or collection. A comparison of the allocators themselves
needs matching allocation, checks and release work.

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
