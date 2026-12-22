# A linked structure

Each round builds a search tree of nodes with two links that change, walks
it in order and drops it. [Short-lived lists](../lists.md) cover links that
never change.

The multiplier leaves one divided by four and the increment is odd, so the
keys pass through every number below 4,096 once before they repeat. Whatever
the shape of the tree, the walk then meets 0 to 4,095 in order. The answer
applies h → 31h + key modulo 2³² to those keys once a round.

Each node checks the memory limit. A round takes from a copy of the heap,
which gives all its nodes back. The C recurs into the left child and loops
over the right. Clang chooses the address of a link before it loads it. The
assembly loads both links beside the key, which shortens the chain of loads
for each level.

## Program and expected output

```dart program.dart
// Arguments: 4096 200

final class Node(final int key) {
  Node? left;
  Node? right;
}

void insert(Node root, int key) {
  var node = root;
  while (true) {
    final next = key < node.key ? node.left : node.right;
    if (next == null) break;
    node = next;
  }
  if (key < node.key) {
    node.left = Node(key);
  } else {
    node.right = Node(key);
  }
}

Node build(int n, int first) {
  final root = Node(first);
  var key = first;
  for (var i = 1; i < n; i++) {
    key = (key * 1229 + 1) & (n - 1);
    insert(root, key);
  }
  return root;
}

int fold(Node? node, int hash) => node == null
    ? hash
    : fold(node.right, (fold(node.left, hash) * 31 + node.key) & 0xffffffff);

void main(List<String> args) {
  final n = int.parse(args[0]);
  final rounds = int.parse(args[1]);
  var hash = 0;
  for (var round = 0; round < rounds; round++) {
    hash = fold(build(n, round), hash);
  }
  print(hash);
}
```

```text stdout
1938178048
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
typedef struct Node Node;
struct Node { int64_t key; Node *left, *right; };
static Node *create(Heap *heap, int64_t key) {
  Node *node = take(heap, sizeof(Node));
  *node = (Node){key, NULL, NULL};
  return node;
}
static void insert(Heap *heap, Node *node, int64_t key) {
  Node **link;
  do link = key < node->key ? &node->left : &node->right;
  while ((node = *link));
  *link = create(heap, key);
}
static Node *build(Heap heap, int64_t n, int64_t key) {
  Node *root = create(&heap, key);
  for (int64_t i = 1; i < n; i++) {
    key = (key * 1229 + 1) & (n - 1);
    insert(&heap, root, key);
  }
  return root;
}
static int64_t fold(Node *node, int64_t hash) {
  if (!node) return hash;
  hash = (fold(node->left, hash) * 31 + node->key) & 0xffffffff;
  return fold(node->right, hash);
}
int64_t run(Heap *heap, int64_t n, int64_t rounds) {
  int64_t hash = 0;
  for (int64_t round = 0; round < rounds; round++)
    hash = fold(build(*heap, n, round), hash);
  return hash;
}
```

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
/* Folds the tree at x0, which is not empty, into w1. Changes only x0, x1
   and x8. */
Lfold:
  stp x19, x30, [sp, #-16]!
Lnode:
  mov x19, x0
  ldr x0, [x19, #8]
  cbz x0, Lown
  bl Lfold
Lown:
  ldr w8, [x19]
  sub w8, w8, w1
  add w1, w8, w1, lsl #5
  ldr x0, [x19, #16]
  cbnz x0, Lnode
  ldp x19, x30, [sp], #16
  ret
/* x2 rounds, x3 n, x4 n - 1, x5 1229, x6 1, x7 heap, x9 next, x10 limit,
   x11 root, x12 key, x13 i, x14 node, x19 round. */
.globl NAME(run)
NAME(run):
  stp x29, x30, [sp, #-32]!
  mov x29, sp
  str x19, [sp, #16]
  mov x7, x0
  mov x3, x1
  sub x4, x1, #1
  mov x5, #1229
  mov x6, #1
  mov x1, #0
  mov x19, #0
  cmp x2, #0
  b.le Ldone
Lround:
  ldp x11, x10, [x7]
  sub x8, x10, x11
  cmp x8, #24
  b.lo Lexhausted
  stp x19, xzr, [x11]
  str xzr, [x11, #16]
  add x9, x11, #24
  mov x12, x19
  mov x13, #1
  b Lmore
Linsert:
  madd x12, x12, x5, x6
  and x12, x12, x4
  mov x15, x11
Ldescend:
  mov x14, x15
  ldr x8, [x14]
  ldp x15, x16, [x14, #8]
  cmp x12, x8
  csel x15, x15, x16, lt
  cbnz x15, Ldescend
  mov x15, #8
  mov x16, #16
  csel x15, x15, x16, lt
  sub x8, x10, x9
  cmp x8, #24
  b.lo Lexhausted
  str x9, [x14, x15]
  stp x12, xzr, [x9]
  str xzr, [x9, #16]
  add x9, x9, #24
  add x13, x13, #1
Lmore:
  cmp x13, x3
  b.lt Linsert
  mov x0, x11
  bl Lfold
  add x19, x19, #1
  cmp x19, x2
  b.lt Lround
Ldone:
  mov x0, x1
  ldr x19, [sp, #16]
  ldp x29, x30, [sp], #32
  ret
Lexhausted:
  bl NAME(exhausted)
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
/* Folds the tree at rdi, which is not empty, into eax. Changes only rdi
   and rax. */
.Lfold:
  push %rbx
.Lnode:
  mov %rdi, %rbx
  mov 8(%rbx), %rdi
  test %rdi, %rdi
  je .Lown
  call .Lfold
.Lown:
  imul $31, %eax, %eax
  add (%rbx), %eax
  mov 16(%rbx), %rdi
  test %rdi, %rdi
  jne .Lnode
  pop %rbx
  ret
/* rsi n, rdx rounds, rcx round, r8 next, r9 limit, r10 root, r11 key,
   rdi node, rbx i, rbp heap, r12 n - 1. */
.p2align 4
.globl NAME(run)
NAME(run):
  push %rbx
  push %rbp
  push %r12
  push %r13
  push %r14
  mov %rdi, %rbp
  lea -1(%rsi), %r12
  xor %eax, %eax
  xor %ecx, %ecx
  test %rdx, %rdx
  jle .Ldone
.Lround:
  mov (%rbp), %r10
  mov 8(%rbp), %r9
  mov %r9, %r13
  sub %r10, %r13
  cmp $24, %r13
  jb .Lexhausted
  mov %rcx, (%r10)
  movq $0, 8(%r10)
  movq $0, 16(%r10)
  lea 24(%r10), %r8
  mov %rcx, %r11
  mov $1, %ebx
  jmp .Lmore
.Linsert:
  imul $1229, %r11, %r11
  inc %r11
  and %r12, %r11
  mov %r10, %r13
.Ldescend:
  mov %r13, %rdi
  mov 8(%rdi), %r13
  mov 16(%rdi), %r14
  cmp (%rdi), %r11
  cmovge %r14, %r13
  test %r13, %r13
  jne .Ldescend
  xor %r14d, %r14d
  cmp (%rdi), %r11
  setge %r14b
  mov %r9, %r13
  sub %r8, %r13
  cmp $24, %r13
  jb .Lexhausted
  mov %r8, 8(%rdi,%r14,8)
  mov %r11, (%r8)
  movq $0, 8(%r8)
  movq $0, 16(%r8)
  add $24, %r8
  inc %rbx
.Lmore:
  cmp %rsi, %rbx
  jl .Linsert
  mov %r10, %rdi
  call .Lfold
  inc %rcx
  cmp %rdx, %rcx
  jl .Lround
.Ldone:
  pop %r14
  pop %r13
  pop %r12
  pop %rbp
  pop %rbx
  ret
.Lexhausted:
  call NAME(exhausted)
```
