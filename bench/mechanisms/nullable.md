# Nullable numbers

The nodes of a tree hold an `int?` and a `double?`. Each round stores both
in every node. Two recursive functions then pass and return the best value
so far, which starts as [null](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L9214).

A node of index i in 1 to 4,095 has i + round as its value. The greatest
count is the greatest value that three does not divide. The least level is
half the least value that five does not divide. Halves are exact, and so is
their sum.

A nullable number is its value and a flag. Both are stored in the node and
passed in registers. The C ABI returns the `double` of such a structure in a
general register on ARM64. The assembly keeps it in a floating-point one. A
call for the left child and a loop over the right remain in the C. The
assembly makes no call for a missing child.

## Native measurements

At [4c5231e3d](https://github.com/medz/dartc/commit/4c5231e3d) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `4095 2000` | 263 M | 261 M | 1.01 | 73 ms | 31 ms | 2.37 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 1.9 / 1.8 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 20,516 / 1,040 | 21,968 / 9,992 | 23,792 / 11,099 |
| File | 49,660 / 33,912 | 35,216 / 70,992 | 36,488 / 24,544 |

With `-O3` GCC puts copies of the recursive functions into themselves, which
makes nine times the code. With `-O2` it takes 62 ms. dartc makes no such copies.
On ARM64 one condition of three comparisons chooses the better number and its
flag, so there is no branch to foresee.

## Program and expected output

```dart program.dart
// Arguments: 4095 2000

final class Node(final int index, final Node? left, final Node? right) {
  int? count;
  double? level;
}

Node? build(int index, int size) => index > size
    ? null
    : Node(index, build(2 * index, size), build(2 * index + 1, size));

void update(Node? node, int round) {
  if (node == null) return;
  final value = node.index + round;
  node.count = value % 3 == 0 ? null : value;
  node.level = value % 5 == 0 ? null : value / 2;
  update(node.left, round);
  update(node.right, round);
}

int? greatest(Node? node, int? best) {
  if (node == null) return best;
  final count = node.count;
  final better = count != null && (best == null || count > best);
  return greatest(node.right, greatest(node.left, better ? count : best));
}

double? least(Node? node, double? best) {
  if (node == null) return best;
  final level = node.level;
  final better = level != null && (best == null || level < best);
  return least(node.right, least(node.left, better ? level : best));
}

void main(List<String> args) {
  final root = build(1, int.parse(args[0]));
  final rounds = int.parse(args[1]);
  var high = 0;
  var low = 0.0;
  for (var round = 0; round < rounds; round++) {
    update(root, round);
    high += greatest(root, null) ?? 0;
    low += least(root, null) ?? 0;
  }
  print(high);
  print(low);
}
```

```text stdout
10188333
1000700.0
```

## Common native caller

```c caller.c
#include "caller.h"
typedef struct Count { int64_t value; bool present; } Count;
typedef struct Level { double value; bool present; } Level;
typedef struct Node Node;
struct Node { int64_t index; Node *left, *right; Count count; Level level; };
extern void run(Node *, int64_t, int64_t *, double *);
static Node *build(Heap *heap, int64_t index, int64_t size) {
  if (index > size) return NULL;
  Node *node = take(heap, sizeof(Node));
  Node *left = build(heap, 2 * index, size);
  *node = (Node){index, left, build(heap, 2 * index + 1, size)};
  return node;
}
int main(int argc, char **argv) {
  Heap heap = reserve();
  int64_t high = 0;
  double low = 0;
  run(build(&heap, 1, input(argv[1])), input(argv[2]), &high, &low);
  printf("%lld\n%.1f\n", (long long)high, low);
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
typedef struct Count { int64_t value; bool present; } Count;
typedef struct Level { double value; bool present; } Level;
typedef struct Node Node;
struct Node { int64_t index; Node *left, *right; Count count; Level level; };
static void update(Node *node, int64_t round) {
  if (!node) return;
  int64_t value = node->index + round;
  node->count.value = value;
  node->count.present = value % 3 != 0;
  node->level.value = value / 2.0;
  node->level.present = value % 5 != 0;
  update(node->left, round);
  update(node->right, round);
}
static Count greatest(Node *node, Count best) {
  if (!node) return best;
  Count count = node->count;
  if (count.present && (!best.present || count.value > best.value))
    best = count;
  return greatest(node->right, greatest(node->left, best));
}
static Level least(Node *node, Level best) {
  if (!node) return best;
  Level level = node->level;
  if (level.present && (!best.present || level.value < best.value))
    best = level;
  return least(node->right, least(node->left, best));
}
void run(Node *root, int64_t rounds, int64_t *high, double *low) {
  for (int64_t round = 0; round < rounds; round++) {
    update(root, round);
    Count count = greatest(root, (Count){0});
    Level level = least(root, (Level){0});
    *high += count.present ? count.value : 0;
    *low += level.present ? level.value : 0;
  }
}
```

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
/* A node holds the index at 0, the children at 8 and 16, the count at 24
   with its flag at 32, and the level at 40 with its flag at 48. x5 is the
   round, x6 and x7 multiply by a third and by two fifths. */
Lupdate:
  stp x19, x30, [sp, #-16]!
1:
  mov x19, x0
  ldr x8, [x19]
  add x8, x8, x5
  smulh x9, x8, x6
  sub x9, x9, x8, asr #63
  add x9, x9, x9, lsl #1
  cmp x8, x9
  cset w9, ne
  str x8, [x19, #24]
  strb w9, [x19, #32]
  scvtf d0, x8, #1
  smulh x9, x8, x7
  asr x9, x9, #1
  sub x9, x9, x8, asr #63
  add x9, x9, x9, lsl #2
  cmp x8, x9
  cset w9, ne
  str d0, [x19, #40]
  strb w9, [x19, #48]
  ldr x0, [x19, #8]
  cbz x0, 2f
  bl Lupdate
2:
  ldr x0, [x19, #16]
  cbnz x0, 1b
  ldp x19, x30, [sp], #16
  ret
/* The best count so far is x1 if w2 is set. The second comparison finds
   the node's count better, the third that it is there. */
Lgreatest:
  stp x19, x30, [sp, #-16]!
1:
  ldr x3, [x0, #24]
  ldrb w4, [x0, #32]
  cmp x3, x1
  ccmp w2, #0, #4, le
  ccmp w4, #0, #4, eq
  csel x1, x3, x1, ne
  orr w2, w2, w4
  ldp x0, x19, [x0, #8]
  cbz x0, 2f
  bl Lgreatest
2:
  mov x0, x19
  cbnz x0, 1b
  ldp x19, x30, [sp], #16
  ret
/* The same for the least level in d1 and w2. */
Lleast:
  stp x19, x30, [sp, #-16]!
1:
  ldr d3, [x0, #40]
  ldrb w4, [x0, #48]
  fcmp d3, d1
  ccmp w2, #0, #4, pl
  ccmp w4, #0, #4, eq
  fcsel d1, d3, d1, ne
  orr w2, w2, w4
  ldp x0, x19, [x0, #8]
  cbz x0, 2f
  bl Lleast
2:
  mov x0, x19
  cbnz x0, 1b
  ldp x19, x30, [sp], #16
  ret
.globl NAME(run)
NAME(run):
  cbz x0, Lempty
  stp x29, x30, [sp, #-16]!
  mov x29, sp
  mov x10, x0
  mov x11, x1
  mov x12, x2
  mov x13, x3
  mov x6, #0x5555555555555555
  movk x6, #0x5556
  mov x7, #0x6666666666666666
  movk x7, #0x6667
  mov x5, #0
  cmp x11, #0
  b.le Ldone
Lround:
  mov x0, x10
  bl Lupdate
  mov x0, x10
  mov x1, #0
  mov w2, #0
  bl Lgreatest
  ldr x8, [x12]
  add x8, x8, x1
  str x8, [x12]
  mov x0, x10
  movi d1, #0
  mov w2, #0
  bl Lleast
  ldr d0, [x13]
  fadd d0, d0, d1
  str d0, [x13]
  add x5, x5, #1
  cmp x5, x11
  b.lt Lround
Ldone:
  ldp x29, x30, [sp], #16
Lempty:
  ret
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
/* A node holds the index at 0, the children at 8 and 16, the count at 24
   with its flag at 32, and the level at 40 with its flag at 48. r8 is the
   round, r9 and r10 multiply by a third and by two fifths, and xmm2 by a
   half. */
.Lupdate:
  push %rbx
1:
  mov %rdi, %rbx
  mov (%rbx), %rcx
  add %r8, %rcx
  mov %rcx, 24(%rbx)
  mov %rcx, %rsi
  sar $63, %rsi
  mov %rcx, %rax
  imul %r9
  sub %rsi, %rdx
  lea (%rdx,%rdx,2), %rdx
  cmp %rdx, %rcx
  setne 32(%rbx)
  pxor %xmm0, %xmm0
  cvtsi2sdq %rcx, %xmm0
  mulsd %xmm2, %xmm0
  movsd %xmm0, 40(%rbx)
  mov %rcx, %rax
  imul %r10
  sar $1, %rdx
  sub %rsi, %rdx
  lea (%rdx,%rdx,4), %rdx
  cmp %rdx, %rcx
  setne 48(%rbx)
  mov 8(%rbx), %rdi
  test %rdi, %rdi
  je 2f
  call .Lupdate
2:
  mov 16(%rbx), %rdi
  test %rdi, %rdi
  jne 1b
  pop %rbx
  ret
/* The best count so far is rax unless ecx is set. r11 becomes whether the
   node's count is better. */
.p2align 4
.Lgreatest:
  push %rbx
1:
  mov 24(%rdi), %rdx
  movzbl 32(%rdi), %esi
  xor %r11d, %r11d
  cmp %rax, %rdx
  setg %r11b
  or %ecx, %r11d
  and %esi, %r11d
  cmovne %rdx, %rax
  xor $1, %esi
  and %esi, %ecx
  mov 16(%rdi), %rbx
  mov 8(%rdi), %rdi
  test %rdi, %rdi
  je 2f
  call .Lgreatest
2:
  mov %rbx, %rdi
  test %rdi, %rdi
  jne 1b
  pop %rbx
  ret
/* The same for the least level in xmm0 and ecx. */
.p2align 4
.Lleast:
  push %rbx
1:
  movsd 40(%rdi), %xmm1
  movzbl 48(%rdi), %esi
  xor %r11d, %r11d
  ucomisd %xmm1, %xmm0
  seta %r11b
  or %ecx, %r11d
  test %esi, %r11d
  je 3f
  movapd %xmm1, %xmm0
3:
  xor $1, %esi
  and %esi, %ecx
  mov 16(%rdi), %rbx
  mov 8(%rdi), %rdi
  test %rdi, %rdi
  je 2f
  call .Lleast
2:
  mov %rbx, %rdi
  test %rdi, %rdi
  jne 1b
  pop %rbx
  ret
.p2align 4
.globl NAME(run)
NAME(run):
  push %rbp
  push %r12
  push %r13
  push %r14
  mov %rdi, %rbp
  mov %rsi, %r12
  mov %rdx, %r13
  mov %rcx, %r14
  movabs $0x5555555555555556, %r9
  movabs $0x6666666666666667, %r10
  movabs $0x3fe0000000000000, %rax
  movq %rax, %xmm2
  xor %r8d, %r8d
  test %rdi, %rdi
  je .Ldone
  test %rsi, %rsi
  jle .Ldone
.Lround:
  mov %rbp, %rdi
  call .Lupdate
  mov %rbp, %rdi
  xor %eax, %eax
  mov $1, %ecx
  call .Lgreatest
  add %rax, (%r13)
  mov %rbp, %rdi
  pxor %xmm0, %xmm0
  mov $1, %ecx
  call .Lleast
  addsd (%r14), %xmm0
  movsd %xmm0, (%r14)
  inc %r8
  cmp %r12, %r8
  jl .Lround
.Ldone:
  pop %r14
  pop %r13
  pop %r12
  pop %rbp
  ret
```
