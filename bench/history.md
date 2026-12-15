# Native controls for the historical programs

Run with the two native compilers and the same target using the
[shared heap command](heap.md). Define `REPEATS` as 1 or 8 for callback programs,
`ROUNDS` as 4 or 32 for sieves and `EXTRA` as 4 or 6 for trees.
The runner builds each caller and one
kernel together with `clang -O2 -g0 -fwrapv`. The caller is common to C
and the corresponding assembly. There is one owner and no independent
worker. The arguments, output check and print frequency are identical
across arms. The runner varies the work, including allocation and output,
to measure the additional time independently of process launch.

## Integer and record callbacks

[sum](programs/sum.dart) and [record_sum](programs/record_sum.dart) use
the same recurrence. Compile the latter with `-DRECORD`. Field projection
after inlining leaves the two terms already in registers. Both inputs
contain one valid decimal argument, `37`. The control parses and checks
it at every invocation. The held-out run calls the original entry eight
times in one process. The independent oracle composes affine maps, with
the mask applied to the low 31 bits in each step.

Keep the literal loop. Also compare the optimized fixed-count form on
both targets. Advancing `v = a * seed + b` by one step replaces `a` with
`31 * a` and `b` with `31 * b + i`, modulo 2³¹. The runner iterates these
two coefficients from 1 and 0 at build time. Both kernels still receive
the parsed seed at run time. Neither the argument nor the expected result
enters the coefficients. The held-out build invokes the same map eight
times, each time parsing the argument and printing the result.

```c sum.caller.c
#include <errno.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#ifndef COUNT
#define COUNT 4000000
#endif
#ifdef FIXED_FACTOR
int64_t runSum(int64_t);
#else
int64_t runSum(int64_t, int64_t);
#endif
int main(int argc, char **argv) {
  for (int i = 0; i < REPEATS; ++i) {
    if (argc != 2) return 1;
    char *end;
    errno = 0;
    int64_t seed = strtoll(argv[1], &end, 10);
    if (errno || end == argv[1] || *end) return 1;
#ifdef FIXED_FACTOR
    printf("%" PRId64 "\n", runSum(seed));
#else
    printf("%" PRId64 "\n", runSum(seed, COUNT));
#endif
  }
}
```

```c sum.kernel.c
#include <stdint.h>
static int64_t combine(int64_t a, int64_t b) {
#ifdef RECORD
  struct {int64_t x, y;} pair = {a,b};
  return pair.x + pair.y;
#else
  return a + b;
#endif
}
#ifdef FIXED_FACTOR
int64_t runSum(int64_t value) {
  uint32_t scaled = (uint32_t)value * FIXED_FACTOR;
  return combine(scaled, FIXED_BIAS) & 0x7fffffff;
}
#else
int64_t runSum(int64_t value, int64_t n) {
  for (int64_t i = 0; i < n; ++i)
    value = combine((value * 31) & 0x7fffffff, i) & 0x7fffffff;
  return value;
}
#endif
```

```asm sum.arm64.S
#ifdef __APPLE__
#define SUM _runSum
#else
#define SUM runSum
#endif
.text
.p2align 2
.globl SUM
SUM:
#ifdef FIXED_FACTOR
  mov w1,#(FIXED_FACTOR & 65535)
  movk w1,#(FIXED_FACTOR >> 16),lsl #16
  mov w2,#(FIXED_BIAS & 65535)
  movk w2,#(FIXED_BIAS >> 16),lsl #16
  madd w0,w0,w1,w2
  and w0,w0,#0x7fffffff
#else
  cmp x1,#0
  b.le 2f
  mov x2,#0
  mov x3,#31
1:
  madd x0,x0,x3,x2
  add x2,x2,#1
  and x0,x0,#0x7fffffff
  cmp x2,x1
  b.lt 1b
2:
#endif
  ret
```

```asm sum.x64.S
.text
.globl runSum
runSum:
#ifdef FIXED_FACTOR
  imul $(FIXED_FACTOR),%edi,%eax
  add $(FIXED_BIAS),%eax
  and $0x7fffffff,%eax
#else
  mov %rdi,%rax
  test %rsi,%rsi
  jle 2f
  xor %ecx,%ecx
1:
  imul $31,%rax,%rax
  add %rcx,%rax
  inc %rcx
  and $0x7fffffff,%eax
  cmp %rsi,%rcx
  jl 1b
2:
#endif
  ret
.section .note.GNU-stack,"",@progbits
```

## Paired sieves

[Both lists](programs/sieve.dart) have 4,000,001 bytes.
Each allocation becomes unreachable on return from its kernel. Reuse one
reservation and reset the entire payload, alternating the two tags for
each pair of calls. The last possible store index is four million and
the last increment cannot overflow. The faster search checks a full
word only when eight initialized bytes remain. All writes are one. Keep
the plain byte search as an independent comparator. Also measure the
word search with `-DPAIRS` on both C and assembly. Each pair of stores
advances by twice the stride. After the first prime above half the limit
there are no remaining stores. Sum the binary bytes of the suffix to
count its zeros. Adding `-DMASKS` to the paired controls replaces dense
stores with two masked words. A stride of three visits positions 0, 3,
6, 9, 12 and 15, so the next position is 18. Check the whole window
before either load. All versions visit every multiple starting at
twice each prime. The independent oracle counts
by least prime factor. The longer input uses thirty-two pairs instead of four.

```c sieve.caller.c
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifndef LIMIT
#define LIMIT 4000000
#endif
#ifndef ROUNDS
#define ROUNDS 4
#endif

typedef struct {
  uint64_t kind, type, count;
  uint8_t data[];
} Bytes;
int64_t sieve(uint8_t *, int64_t);

// The sole allocation is unreachable at return. Reuse that space.
static int64_t run(Bytes *a, int64_t limit, uint64_t tag) {
  a->kind = tag;
  a->type = 0;
  a->count = limit + 1;
  memset(a->data, 0, limit + 1);
  return sieve(a->data, limit);
}

int main(void) {
  Bytes *a = malloc(sizeof(Bytes) + LIMIT + 1);
  if (!a) return 1;
  for (int i = 0; i < ROUNDS; ++i) {
    printf("%lld\n", (long long)run(a, LIMIT, 1));
    printf("%lld\n", (long long)run(a, LIMIT, 2));
  }
  free(a);
}
```

```c sieve.kernel.c
#include <stdint.h>
#include <string.h>

#ifdef MASKS
static inline int64_t mark(uint8_t *a, int64_t j, int64_t n,
                           int step, uint64_t lo, uint64_t hi) {
  for (; j + 15 <= n; j += step) {
    uint64_t pair[2];
    memcpy(pair, a + j, 16);
    pair[0] |= lo;
    pair[1] |= hi;
    memcpy(a + j, pair, 16);
  }
  return j;
}
#endif

int64_t sieve(uint8_t *a, int64_t n) {
  int64_t count = 0;
  for (int64_t i = 2; i <= n; i++) {
    // Only 0 and 1 occur. Scan within the initialized portion.
    while (i + 7 <= n) {
      uint64_t word;
      memcpy(&word, a + i, sizeof word);
      uint64_t hits = ~word & UINT64_C(0x0101010101010101);
      if (hits) {
        i += __builtin_ctzll(hits) >> 3;
        goto prime;
      }
      i += 8;
    }
    while (i <= n && a[i]) i++;
    if (i > n) break;
  prime:
#ifdef PAIRS
    if (n < i + i) {
      int64_t ones = 0;
      for (int64_t j = i; j + 7 <= n; j += 8) {
        uint64_t word;
        memcpy(&word, a + j, sizeof word);
        ones += (word * UINT64_C(0x0101010101010101)) >> 56;
      }
      for (int64_t j = i + ((n + 1 - i) & -8); j <= n; j++) ones += a[j];
      return count + (n + 1 - i) - ones;
    }
    count++;
    int64_t j = i + i;
#ifdef MASKS
    if (i <= 4) {
      const uint64_t even = UINT64_C(0x0001000100010001);
      const uint64_t third = UINT64_C(0x0001000001000001);
      const uint64_t fourth = UINT64_C(0x0000000100000001);
      if (i == 2) j = mark(a, j, n, 16, even, even);
      if (i == 3) j = mark(a, j, n, 18, third, third << 8);
      if (i == 4) j = mark(a, j, n, 16, fourth, fourth);
    }
#endif
    for (; j <= n - i; j += 2 * i) {
      a[j] = 1;
      a[j + i] = 1;
    }
    if (j <= n) a[j] = 1;
#else
    count++;
    for (int64_t j = i + i; j <= n; j += i) a[j] = 1;
#endif
  }
  return count;
}
```

```asm sieve.arm64.S
#ifdef __APPLE__
#define SIEVE _sieve
#else
#define SIEVE sieve
#endif
.text
.p2align 4
.globl SIEVE
SIEVE:
  mov x2, #2
  mov x3, #0
  mov w5, #1
  mov x6, #0x0101010101010101
  sub x7, x1, #7
1:
  cmp x2, x7
  b.gt 5f
  ldr x4, [x0, x2]
  bic x4, x6, x4
  cbnz x4, 2f
  add x2, x2, #8
  b 1b
2:
  rbit x4, x4
  clz x4, x4
  add x2, x2, x4, lsr #3
3:
#ifdef PAIRS
  add x8, x2, x2
  cmp x8, x1
  b.gt 8f
  add x3, x3, #1
  mov x4, x8
#ifdef MASKS
  cmp x2, #4
  b.gt 15f
  mov x12, #16
  mov x10, #0x0000000100000001
  b.eq 11f
  cmp x2, #2
  mov x10, #0x0001000100010001
  b.eq 11f
  mov x12, #18
  mov x10, #1
  orr x10, x10, x10, lsl #24
  orr x10, x10, x10, lsl #48
  lsl x11, x10, #8
  b 12f
11:
  mov x11, x10
12:
  sub x13, x1, #15
  cmp x4, x13
  b.gt 15f
13:
  add x14, x0, x4
  ldp x9, x15, [x14]
  add x4, x4, x12
  orr x9, x9, x10
  orr x15, x15, x11
  stp x9, x15, [x14]
  cmp x4, x13
  b.le 13b
  cmp x4, x1
  b.gt 6f
15:
#endif
  add x9, x4, x2
  cmp x9, x1
  b.gt 10f
4:
  strb w5, [x0, x4]
  strb w5, [x0, x9]
  add x4, x4, x8
  add x9, x9, x8
  cmp x9, x1
  b.le 4b
  cmp x4, x1
  b.gt 6f
10:
  strb w5, [x0, x4]
#else
  add x3, x3, #1
  add x4, x2, x2
  cmp x4, x1
  b.gt 6f
4:
  strb w5, [x0, x4]
  add x4, x4, x2
  cmp x4, x1
  b.le 4b
#endif
6:
  add x2, x2, #1
  b 1b
5:
  cmp x2, x1
  b.gt 7f
  ldrb w4, [x0, x2]
  cbz w4, 3b
  add x2, x2, #1
  b 5b
#ifdef PAIRS
8:
  sub x4, x1, x2
  add x3, x3, x4
  add x3, x3, #1
9:
  cmp x2, x7
  b.gt 10f
  ldr x4, [x0, x2]
  add x2, x2, #8
  mul x4, x4, x6
  sub x3, x3, x4, lsr #56
  b 9b
10:
  cmp x2, x1
  b.gt 7f
  ldrb w4, [x0, x2]
  add x2, x2, #1
  sub x3, x3, x4
  b 10b
#endif
7:
  mov x0, x3
  ret
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
```

```asm sieve.x64.S
.text
.p2align 4
.globl sieve
sieve:
  mov $2, %ecx
  xor %eax, %eax
  movabs $0x0101010101010101, %r8
  lea -7(%rsi), %r9
1:
  cmp %r9, %rcx
  jg 5f
  mov (%rdi,%rcx), %rdx
  not %rdx
  and %r8, %rdx
  jne 2f
  add $8, %rcx
  jmp 1b
2:
  bsf %rdx, %rdx
  shr $3, %rdx
  add %rdx, %rcx
3:
#ifdef PAIRS
  lea (%rcx,%rcx), %r10
  cmp %rsi, %r10
  jg 8f
  inc %rax
  mov %r10, %rdx
#ifdef MASKS
  cmp $4, %rcx
  jg 15f
  mov $16, %r8d
  movabs $0x0000000100000001, %r10
  je 11f
  cmp $2, %rcx
  movabs $0x0001000100010001, %r10
  je 11f
  mov $18, %r8d
  movabs $0x0001000001000001, %r10
  movabs $0x0100000100000100, %r11
  jmp 12f
11:
  mov %r10, %r11
12:
  lea -15(%rsi), %r9
  cmp %r9, %rdx
  jg 14f
13:
  or %r10, (%rdi,%rdx)
  or %r11, 8(%rdi,%rdx)
  add %r8, %rdx
  cmp %r9, %rdx
  jle 13b
14:
  movabs $0x0101010101010101, %r8
  lea -7(%rsi), %r9
  lea (%rcx,%rcx), %r10
  cmp %rsi, %rdx
  jg 6f
15:
#endif
  lea (%rdx,%rcx), %r11
  cmp %rsi, %r11
  jg 10f
4:
  movb $1, (%rdi,%rdx)
  movb $1, (%rdi,%r11)
  add %r10, %rdx
  add %r10, %r11
  cmp %rsi, %r11
  jle 4b
  cmp %rsi, %rdx
  jg 6f
10:
  movb $1, (%rdi,%rdx)
#else
  inc %rax
  lea (%rcx,%rcx), %rdx
  cmp %rsi, %rdx
  jg 6f
4:
  movb $1, (%rdi,%rdx)
  add %rcx, %rdx
  cmp %rsi, %rdx
  jle 4b
#endif
6:
  inc %rcx
  jmp 1b
5:
  cmp %rsi, %rcx
  jg 7f
  cmpb $0, (%rdi,%rcx)
  je 3b
  inc %rcx
  jmp 5b
#ifdef PAIRS
8:
  lea 1(%rax,%rsi), %rax
  sub %rcx, %rax
9:
  cmp %r9, %rcx
  jg 10f
  mov (%rdi,%rcx), %rdx
  add $8, %rcx
  imul %r8, %rdx
  shr $56, %rdx
  sub %rdx, %rax
  jmp 9b
10:
  cmp %rsi, %rcx
  jg 7f
  movzbl (%rdi,%rcx), %edx
  inc %rcx
  sub %rdx, %rax
  jmp 10b
#endif
7:
  ret
.section .note.GNU-stack,"",@progbits
```

```c bytes.kernel.c
#include <stdint.h>

// Positive i and j are bounded by limit at each access. Neither
// twice the limit nor the last increment can overflow.
int64_t sieve(uint8_t *composite, int64_t limit) {
  int64_t count = 0;
  for (int64_t i = 2; i <= limit; i++) {
    if (composite[i]) continue;
    count++;
    for (int64_t j = i + i; j <= limit; j += i) composite[j] = 1;
  }
  return count;
}
```

```asm bytes.arm64.S
#ifdef __APPLE__
#define SIEVE _sieve
#else
#define SIEVE sieve
#endif
.text
.p2align 4
.globl SIEVE
SIEVE:
  mov x2, #2
  mov x3, #0
  mov w5, #1
  cmp x2, x1
  b.gt 4f
1:
  ldrb w4, [x0, x2]
  cbnz w4, 3f
  add x3, x3, #1
  add x4, x2, x2
  cmp x4, x1
  b.gt 3f
2:
  strb w5, [x0, x4]
  add x4, x4, x2
  cmp x4, x1
  b.le 2b
3:
  add x2, x2, #1
  cmp x2, x1
  b.le 1b
4:
  mov x0, x3
  ret
```

```asm bytes.x64.S
.text
.p2align 4
.globl sieve
sieve:
  mov $2, %ecx
  xor %eax, %eax
  cmp %rsi, %rcx
  jg 4f
1:
  cmpb $0, (%rdi,%rcx)
  jne 3f
  inc %rax
  lea (%rcx,%rcx), %rdx
  cmp %rsi, %rdx
  jg 3f
2:
  movb $1, (%rdi,%rdx)
  add %rcx, %rdx
  cmp %rsi, %rdx
  jle 2b
3:
  inc %rcx
  cmp %rsi, %rcx
  jle 1b
4:
  ret
.section .note.GNU-stack,"",@progbits
```

## Immutable trees

[Trees](programs/trees.dart) retains one complete depth-sixteen tree
while a second is constructed, read and discarded. The exact maximum
number of simultaneous nodes is twice 131,071. Reserve that many slots
and rewind the local cursor after the count. Each inner node links two
distinct children and both references point within its own generation.
There are no stores to the kept tree. The result at depth `d` is
`(2^(d+1)-1) * 2^(20-d)`, followed by the size of the kept tree.
The longer input quadruples the transient count at every depth.

```c tree.h
#include <stdint.h>
typedef struct node {
  uintptr_t tag;
  struct node *left, *right;
} Tree;
Tree *make(int64_t depth, Tree **cursor);
int64_t count(const Tree *tree);
```

```c trees.caller.c
#include "tree.h"
#include <stdio.h>
#include <stdlib.h>
#ifndef MOST
#define MOST 16
#endif

static int64_t nodes(int depth) { return (2LL << depth) - 1; }

int main(void) {
  // The kept and transient trees are the only simultaneous roots.
  Tree *arena = malloc(2 * nodes(MOST) * sizeof(*arena));
  if (!arena) return 1;
  Tree *next = arena;
  Tree *kept = make(MOST, &next);
  for (int d = 4; d <= MOST; d += 4) {
    int64_t sum = 0;
    for (int i = 0; i < 1 << (MOST - d + EXTRA); i++) {
      Tree *p = next;
      sum += count(make(d, &p));
    }
    printf("%d %lld\n", d, (long long)sum);
  }
  printf("%lld\n", (long long)count(kept));
  free(arena);
}
```

```c trees.kernel.c
#include "tree.h"

Tree *make(int64_t depth, Tree **cursor) {
  Tree *left = 0, *right = 0;
  if (depth != 0) {
    left = make(depth - 1, cursor);
    right = make(depth - 1, cursor);
  }
  Tree *p = (*cursor)++;
  *p = (Tree){1, left, right};
  return p;
}

int64_t count(const Tree *tree) {
  const Tree *left = tree->left, *right = tree->right;
  if (!left || !right) return 1;
  return 1 + count(left) + count(right);
}
```

```asm trees.arm64.S
#ifdef __APPLE__
#define MAKE _make
#define COUNT _count
#else
#define MAKE make
#define COUNT count
#endif
.text
.p2align 4
.globl MAKE
MAKE:
  cbnz x0, 1f
  ldr x0, [x1]
  mov w2, #1
  add x3, x0, #24
  stp x2, xzr, [x0]
  str xzr, [x0, #16]
  str x3, [x1]
  ret
1:
  stp x29, x30, [sp, #-48]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  str x21, [sp, #32]
  sub x19, x0, #1
  mov x20, x1
  mov x0, x19
  bl MAKE
  mov x21, x0
  mov x0, x19
  mov x1, x20
  bl MAKE
  ldr x1, [x20]
  mov w2, #1
  add x3, x1, #24
  stp x2, x21, [x1]
  str x0, [x1, #16]
  str x3, [x20]
  mov x0, x1
  ldr x21, [sp, #32]
  ldp x19, x20, [sp, #16]
  ldp x29, x30, [sp], #48
  ret

.p2align 4
.globl COUNT
COUNT:
  stp x29, x30, [sp, #-32]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  mov x19, #0
1:
  ldp x0, x20, [x0, #8]
  add x19, x19, #1
  cbz x0, 2f
  cbz x20, 2f
  bl COUNT
  add x19, x19, x0
  mov x0, x20
  b 1b
2:
  mov x0, x19
  ldp x19, x20, [sp, #16]
  ldp x29, x30, [sp], #32
  ret
```

```asm trees.x64.S
.text
.p2align 4
.globl make
make:
  test %rdi, %rdi
  jnz 1f
  mov (%rsi), %rax
  movq $1, (%rax)
  movq $0, 8(%rax)
  movq $0, 16(%rax)
  addq $24, (%rsi)
  ret
1:
  push %r12
  push %r13
  push %r14
  dec %rdi
  mov %rdi, %r12
  mov %rsi, %r13
  call make
  mov %rax, %r14
  mov %r12, %rdi
  mov %r13, %rsi
  call make
  mov (%r13), %rcx
  movq $1, (%rcx)
  mov %r14, 8(%rcx)
  mov %rax, 16(%rcx)
  addq $24, (%r13)
  mov %rcx, %rax
  pop %r14
  pop %r13
  pop %r12
  ret

.p2align 4
.globl count
count:
  push %rbx
  push %r12
  push %r13
  xor %ebx, %ebx
1:
  mov 16(%rdi), %r12
  mov 8(%rdi), %rdi
  inc %rbx
  test %rdi, %rdi
  jz 2f
  test %r12, %r12
  jz 2f
  call count
  add %rax, %rbx
  mov %r12, %rdi
  jmp 1b
2:
  mov %rbx, %rax
  pop %r13
  pop %r12
  pop %rbx
  ret
.section .note.GNU-stack,"",@progbits
```
