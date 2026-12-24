# A generic container

One `Stack<E>` holds numbers and another holds objects, so an element is an
integer in one and a reference in the other. The objects of a round die with
it. The stacks keep their storage.

With n elements and r rounds each round adds the sum of i(i + round). The
answer is r(n - 1)n(2n - 1)/6 + (n(n - 1)/2)(r(r - 1)/2).

Both stacks share one element type of eight bytes. An addition checks the
capacity and doubles it when the stack is full. [Removing needs a stack that
is not empty](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/list.dart#L702-L710). Each object checks the memory
limit. Clang proves the first removal safe from the loop condition and tests
the other stack once a round. The assembly tests it for each element.

## Native measurements

At [c4bab36d1](https://github.com/medz/dartc/commit/c4bab36d1) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `1000 50000` | 268 M | 166 M | 1.61 | 102 ms | 55 ms | 1.85 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.2 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 18,592 / 972 | 19,952 / 1,184 | 21,584 / 1,187 |
| File | 49,643 / 33,944 | 32,144 / 70,992 | 33,192 / 16,368 |

The control knows when the objects of a round die and starts each round at the
same address, so its 8 KB stay in the nearest cache. A collector learns that
later, and its objects pass through the memory in between. The same C with a
word for the class in each object takes 175 M if it starts again after 64 KB,
and 315 M after 256 KB. dartc is between them.

## Program and expected output

```dart program.dart
// Arguments: 1000 50000

final class Stack<E> {
  final List<E> _elements = [];

  bool get isNotEmpty => _elements.isNotEmpty;

  void push(E element) => _elements.add(element);

  E pop() => _elements.removeLast();
}

final class Weight(final int grams);

int total(int n, int rounds) {
  final counts = Stack<int>();
  final weights = Stack<Weight>();
  var total = 0;
  for (var round = 0; round < rounds; round++) {
    for (var i = 0; i < n; i++) {
      counts.push(i);
      weights.push(Weight(i + round));
    }
    while (counts.isNotEmpty) {
      total += counts.pop() * weights.pop().grams;
    }
  }
  return total;
}

void main(List<String> args) {
  print(total(int.parse(args[0]), int.parse(args[1])));
}
```

```text stdout
641004187500000
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t total(Heap *, Heap *, int64_t, int64_t);
int main(int argc, char **argv) {
  Heap lists = reserve(), objects = reserve();
  int64_t n = input(argv[1]), rounds = input(argv[2]);
  printf("%lld\n", (long long)total(&lists, &objects, n, rounds));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
typedef struct Weight { int64_t grams; } Weight;
typedef union Element { int64_t count; Weight *weight; } Element;
typedef struct Stack { Element *elements; int64_t length, capacity; } Stack;
static Stack stack(Heap *lists) {
  return (Stack){take(lists, 8 * sizeof(Element)), 0, 8};
}
static void push(Heap *lists, Stack *stack, Element element) {
  if (stack->length == stack->capacity) {
    stack->elements = widen(lists, stack->elements,
      stack->capacity * sizeof(Element));
    stack->capacity *= 2;
  }
  stack->elements[stack->length++] = element;
}
static Element pop(Stack *stack) {
  if (stack->length == 0) outside();
  return stack->elements[--stack->length];
}
int64_t total(Heap *lists, Heap *objects, int64_t n, int64_t rounds) {
  Stack counts = stack(lists), weights = stack(lists);
  int64_t total = 0;
  for (int64_t round = 0; round < rounds; round++) {
    Heap heap = *objects;
    for (int64_t i = 0; i < n; i++) {
      push(lists, &counts, (Element){.count = i});
      Weight *weight = take(&heap, sizeof(Weight));
      weight->grams = i + round;
      push(lists, &weights, (Element){.weight = weight});
    }
    while (counts.length != 0) {
      int64_t count = pop(&counts).count;
      total += count * pop(&weights).weight->grams;
    }
  }
  return total;
}
```

## AArch64

```asm arm64.S
#include "control.h"
/* x19 lists, x20 objects, x21 n, x22 rounds, x27 round, x28 total.
   x23 and x24 hold the elements and capacity of the counts, x25 and x26
   those of the weights, x10 and x11 the two lengths. x12 and x13 are the
   next object and the limit. */
.macro widen elements, capacity
  stp x10, x11, [sp, #96]
  stp x12, x13, [sp, #112]
  mov x0, x19
  mov x1, \elements
  lsl x2, \capacity, #3
  lsl \capacity, \capacity, #1
  bl NAME(widen)
  mov \elements, x0
  ldp x10, x11, [sp, #96]
  ldp x12, x13, [sp, #112]
.endm
.p2align 2
.globl NAME(total)
NAME(total):
  stp x29, x30, [sp, #-128]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  stp x21, x22, [sp, #32]
  stp x23, x24, [sp, #48]
  stp x25, x26, [sp, #64]
  stp x27, x28, [sp, #80]
  mov x19, x0
  mov x20, x1
  mov x21, x2
  mov x22, x3
  ldp x23, x8, [x19]
  sub x8, x8, x23
  cmp x8, #128
  b.lo Lexhausted
  add x25, x23, #64
  add x8, x23, #128
  str x8, [x19]
  mov x24, #8
  mov x26, #8
  mov x27, #0
  mov x28, #0
  cmp x22, #0
  b.le Ldone
Lround:
  mov x10, #0
  mov x11, #0
  ldp x12, x13, [x20]
  cmp x21, #0
  b.le Lnext
Lpush:
  cmp x10, x24
  b.eq LwidenCounts
LpushCount:
  str x10, [x23, x10, lsl #3]
  sub x8, x13, x12
  cmp x8, #8
  b.lo Lexhausted
  add x8, x10, x27
  str x8, [x12]
  cmp x11, x26
  b.eq LwidenWeights
LpushWeight:
  str x12, [x25, x11, lsl #3]
  add x12, x12, #8
  add x11, x11, #1
  add x10, x10, #1
  cmp x10, x21
  b.lt Lpush
Lpop:
  sub x10, x10, #1
  cbz x11, Loutside
  sub x11, x11, #1
  ldr x8, [x25, x11, lsl #3]
  ldr x9, [x23, x10, lsl #3]
  ldr x8, [x8]
  madd x28, x9, x8, x28
  cbnz x10, Lpop
Lnext:
  add x27, x27, #1
  cmp x27, x22
  b.lt Lround
Ldone:
  mov x0, x28
  ldp x19, x20, [sp, #16]
  ldp x21, x22, [sp, #32]
  ldp x23, x24, [sp, #48]
  ldp x25, x26, [sp, #64]
  ldp x27, x28, [sp, #80]
  ldp x29, x30, [sp], #128
  ret
LwidenCounts:
  widen x23, x24
  b LpushCount
LwidenWeights:
  widen x25, x26
  b LpushWeight
Lexhausted:
  bl NAME(exhausted)
Loutside:
  bl NAME(outside)
```

## System V AMD64

```asm x64.S
#include "control.h"
/* rbx and r12 hold the elements and capacity of the counts, rbp and r13
   those of the weights, rax and r8 the two lengths, r14 the round and r15
   the total. r9 and r10 are the next object and the limit, rdi is n. The
   stack holds lists, objects, n and rounds. */
.macro widen elements, capacity
  mov %rax, 32(%rsp)
  mov %r8, 40(%rsp)
  mov %r9, 48(%rsp)
  mov %r10, 56(%rsp)
  mov (%rsp), %rdi
  mov \elements, %rsi
  lea (,\capacity,8), %rdx
  add \capacity, \capacity
  call NAME(widen)
  mov %rax, \elements
  mov 16(%rsp), %rdi
  mov 32(%rsp), %rax
  mov 40(%rsp), %r8
  mov 48(%rsp), %r9
  mov 56(%rsp), %r10
.endm
.p2align 4
.globl NAME(total)
NAME(total):
  push %rbx
  push %rbp
  push %r12
  push %r13
  push %r14
  push %r15
  sub $72, %rsp
  mov %rdi, (%rsp)
  mov %rsi, 8(%rsp)
  mov %rdx, 16(%rsp)
  mov %rcx, 24(%rsp)
  mov (%rdi), %rbx
  mov 8(%rdi), %rax
  sub %rbx, %rax
  cmp $128, %rax
  jb .Lexhausted
  lea 64(%rbx), %rbp
  lea 128(%rbx), %rax
  mov %rax, (%rdi)
  mov $8, %r12d
  mov $8, %r13d
  xor %r14d, %r14d
  xor %r15d, %r15d
  test %rcx, %rcx
  jle .Ldone
.Lround:
  mov 8(%rsp), %rax
  mov (%rax), %r9
  mov 8(%rax), %r10
  mov 16(%rsp), %rdi
  xor %eax, %eax
  xor %r8d, %r8d
  test %rdi, %rdi
  jle .Lnext
.Lpush:
  cmp %r12, %rax
  je .LwidenCounts
.LpushCount:
  mov %rax, (%rbx,%rax,8)
  mov %r10, %r11
  sub %r9, %r11
  cmp $8, %r11
  jb .Lexhausted
  lea (%rax,%r14), %r11
  mov %r11, (%r9)
  cmp %r13, %r8
  je .LwidenWeights
.LpushWeight:
  mov %r9, (%rbp,%r8,8)
  add $8, %r9
  inc %r8
  inc %rax
  cmp %rdi, %rax
  jl .Lpush
.Lpop:
  test %r8, %r8
  je .Loutside
  mov -8(%rbp,%r8,8), %r11
  mov (%r11), %r11
  imul -8(%rbx,%rax,8), %r11
  add %r11, %r15
  dec %r8
  dec %rax
  jne .Lpop
.Lnext:
  inc %r14
  cmp 24(%rsp), %r14
  jl .Lround
.Ldone:
  mov %r15, %rax
  add $72, %rsp
  pop %r15
  pop %r14
  pop %r13
  pop %r12
  pop %rbp
  pop %rbx
  ret
.LwidenCounts:
  widen %rbx, %r12
  jmp .LpushCount
.LwidenWeights:
  widen %rbp, %r13
  jmp .LpushWeight
.Lexhausted:
  call NAME(exhausted)
.Loutside:
  call NAME(outside)
```
