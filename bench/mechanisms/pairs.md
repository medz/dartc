# A list of pairs

Each round adds pairs of integers to a growable list, exchanges the two
fields of each and sums their products. Records have no identity to keep:
[`identical` may tell apart records that are
equivalent](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L640-L644).

The pair (i, 2i) becomes (2i, i + round). With n pairs and r rounds the
answer is 2r(n - 1)n(2n - 1)/6 + 2(n(n - 1)/2)(r(r - 1)/2).

The list stores the two fields of a pair side by side. An addition checks
the capacity, and the storage moves to twice the room when it is full. The
later loops run below the length, which needs no other check. All three
loops remain in the C. Clang exchanges and adds several pairs at a time. The
assembly takes one at a time.

## Program and expected output

```dart program.dart
// Arguments: 1000 50000

int exchange(int n, int round) {
  final pairs = <(int, int)>[];
  for (var i = 0; i < n; i++) {
    pairs.add((i, 2 * i));
  }
  for (var i = 0; i < pairs.length; i++) {
    final (a, b) = pairs[i];
    pairs[i] = (b, a + round);
  }
  var sum = 0;
  for (final (a, b) in pairs) {
    sum += a * b;
  }
  return sum;
}

void main(List<String> args) {
  final n = int.parse(args[0]);
  final rounds = int.parse(args[1]);
  var total = 0;
  for (var round = 0; round < rounds; round++) {
    total += exchange(n, round);
  }
  print(total);
}
```

```text stdout
1282008375000000
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t run(Heap *, int64_t, int64_t);
int main(int argc, char **argv) {
  Heap heap = reserve();
  int64_t n = input(argv[1]), rounds = input(argv[2]);
  printf("%lld\n", (long long)run(&heap, n, rounds));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
typedef struct Pair { int64_t a, b; } Pair;
static int64_t exchange(Heap heap, int64_t n, int64_t round) {
  int64_t length = 0, capacity = 8, sum = 0;
  Pair *pairs = take(&heap, capacity * sizeof(Pair));
  for (int64_t i = 0; i < n; i++) {
    if (length == capacity) {
      pairs = widen(&heap, pairs, capacity * sizeof(Pair));
      capacity *= 2;
    }
    pairs[length++] = (Pair){i, 2 * i};
  }
  for (int64_t i = 0; i < length; i++)
    pairs[i] = (Pair){pairs[i].b, pairs[i].a + round};
  for (int64_t i = 0; i < length; i++) sum += pairs[i].a * pairs[i].b;
  return sum;
}
int64_t run(Heap *heap, int64_t n, int64_t rounds) {
  int64_t total = 0;
  for (int64_t round = 0; round < rounds; round++)
    total += exchange(*heap, n, round);
  return total;
}
```

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
/* x19 heap, x20 n, x21 rounds, x22 round, x23 total, x24 start of the
   round's memory, x25 pairs, x26 capacity. */
.globl NAME(run)
NAME(run):
  stp x29, x30, [sp, #-80]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  stp x21, x22, [sp, #32]
  stp x23, x24, [sp, #48]
  stp x25, x26, [sp, #64]
  mov x19, x0
  mov x20, x1
  mov x21, x2
  mov x22, #0
  mov x23, #0
  cmp x21, #0
  b.le Ldone
Lround:
  ldp x24, x8, [x19]
  sub x8, x8, x24
  cmp x8, #128
  b.lo Lexhausted
  add x8, x24, #128
  str x8, [x19]
  mov x25, x24
  mov x26, #8
  mov x9, #0
  cmp x20, #0
  b.le Lnext
Ladd:
  cmp x9, x26
  b.eq Lwiden
Lstore:
  lsl x10, x9, #1
  add x11, x25, x9, lsl #4
  stp x9, x10, [x11]
  add x9, x9, #1
  cmp x9, x20
  b.lt Ladd
  mov x10, x25
  add x11, x25, x9, lsl #4
Lexchange:
  ldp x12, x13, [x10]
  add x12, x12, x22
  stp x13, x12, [x10], #16
  cmp x10, x11
  b.ne Lexchange
  mov x10, x25
Lsum:
  ldp x12, x13, [x10], #16
  madd x23, x12, x13, x23
  cmp x10, x11
  b.ne Lsum
Lnext:
  str x24, [x19]
  add x22, x22, #1
  cmp x22, x21
  b.lt Lround
Ldone:
  mov x0, x23
  ldp x19, x20, [sp, #16]
  ldp x21, x22, [sp, #32]
  ldp x23, x24, [sp, #48]
  ldp x25, x26, [sp, #64]
  ldp x29, x30, [sp], #80
  ret
Lwiden:
  mov x0, x19
  mov x1, x25
  lsl x2, x26, #4
  lsl x26, x26, #1
  bl NAME(widen)
  mov x25, x0
  lsr x9, x26, #1
  b Lstore
Lexhausted:
  bl NAME(exhausted)
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
/* rbx heap, rbp n, r12 rounds, r13 round, r14 total, r15 pairs, rcx
   capacity. The start of the round's memory is at rsp. */
.globl NAME(run)
NAME(run):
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
  xor %r13d, %r13d
  xor %r14d, %r14d
  test %rdx, %rdx
  jle .Ldone
.Lround:
  mov (%rbx), %r15
  mov 8(%rbx), %rax
  sub %r15, %rax
  cmp $128, %rax
  jb .Lexhausted
  mov %r15, (%rsp)
  lea 128(%r15), %rax
  mov %rax, (%rbx)
  mov $8, %ecx
  xor %eax, %eax
  test %rbp, %rbp
  jle .Lnext
.Ladd:
  cmp %rcx, %rax
  je .Lwiden
.Lstore:
  mov %rax, %rdx
  shl $4, %rdx
  lea (%rax,%rax), %rsi
  mov %rax, (%r15,%rdx)
  mov %rsi, 8(%r15,%rdx)
  inc %rax
  cmp %rbp, %rax
  jl .Ladd
  shl $4, %rax
  add %r15, %rax
  movq %r13, %xmm1
  pslldq $8, %xmm1
  mov %r15, %rdx
.Lexchange:
  movdqu (%rdx), %xmm0
  pshufd $0x4e, %xmm0, %xmm0
  paddq %xmm1, %xmm0
  movdqu %xmm0, (%rdx)
  add $16, %rdx
  cmp %rax, %rdx
  jne .Lexchange
  mov %r15, %rdx
.Lsum:
  mov (%rdx), %rcx
  imul 8(%rdx), %rcx
  add %rcx, %r14
  add $16, %rdx
  cmp %rax, %rdx
  jne .Lsum
.Lnext:
  mov (%rsp), %rax
  mov %rax, (%rbx)
  inc %r13
  cmp %r12, %r13
  jl .Lround
.Ldone:
  mov %r14, %rax
  add $24, %rsp
  pop %r15
  pop %r14
  pop %r13
  pop %r12
  pop %rbp
  pop %rbx
  ret
.Lwiden:
  mov %rcx, 8(%rsp)
  mov %rbx, %rdi
  mov %r15, %rsi
  mov %rcx, %rdx
  shl $4, %rdx
  call NAME(widen)
  mov %rax, %r15
  mov 8(%rsp), %rax
  lea (%rax,%rax), %rcx
  jmp .Lstore
.Lexhausted:
  call NAME(exhausted)
```
