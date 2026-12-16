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
Also measure the [independent command implementations](decimal.md)
that include digit conversion and descriptor handling in the binary.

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

[Both lists](programs/sieve.dart) have 4,000,001 binary elements.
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
before either load. These byte controls visit every multiple starting at twice
each prime. The independent oracle counts
by least prime factor. The longer input uses thirty-two pairs instead of four.

Also run both one-bit kernels with `-DPACKED`. Keep the byte count in the
header and clear the same rounded payload as the compiler. Read whole words
from aligned positions during the search. At a stride up to 56 precompute
one pattern for every full window. Start the pattern at bit zero and shift
by the first index modulo eight. The last set bit is at most 56 + 7. Each
remaining pair, including sparse stores, updates two individually addressed
bits. Count the trailing zeros as the suffix length minus its population.

Retain this packed traversal from twice the factor. Also measure both
kernels with `-DPACKED -DTRIANGLE`. Start at the diagonal product and
advance by twice the factor after row two. Every skipped product also
belongs to an earlier row. Once the square exceeds the last index, count
the remaining zeros including the current hit. Keep the same allocation,
initialization, search, checks, return values and pairs of calls.

After these comparisons on Linux x64, a separate build of the diagonal
kernels adds `-DPHASES`. Each `sieve-phases` row gives pairs per program,
round (−1 for warmup), tool, marking ns and suffix counting ns. Both
intervals include clock overhead. Their sum excludes initialization and
output. Keep these diagnostic samples out of the program comparisons.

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
#ifdef PACKED
  uint64_t data[];
#else
  uint8_t data[];
#endif
} Bytes;
int64_t sieve(uint8_t *, int64_t);

#ifdef PHASES
#include <time.h>
static int64_t split, marking, counting;
static int64_t now(void) {
  struct timespec t;
  if (clock_gettime(CLOCK_MONOTONIC, &t)) abort();
  return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}
void start_count(void) { split = now(); }
#endif

#ifdef PACKED
#define COUNT(limit) ((limit) / 8 + 1)
#define EXTENT(limit) (((limit) / 64 + 1) * 8)
#else
#define COUNT(limit) ((limit) + 1)
#define EXTENT(limit) COUNT(limit)
#endif

// The sole allocation is unreachable at return. Reuse that space.
static int64_t run(Bytes *a, int64_t limit, uint64_t tag) {
  a->kind = tag;
  a->type = 0;
  a->count = COUNT(limit);
  memset(a->data, 0, EXTENT(limit));
#ifdef PHASES
  int64_t start = now(), result = sieve((uint8_t *)a->data, limit);
  int64_t end = now();
  if (split <= start || split >= end) abort();
  marking += split - start;
  counting += end - split;
  return result;
#else
  return sieve((uint8_t *)a->data, limit);
#endif
}

int main(void) {
  Bytes *a = malloc(sizeof(Bytes) + EXTENT(LIMIT));
  if (!a) return 1;
  for (int i = 0; i < ROUNDS; ++i) {
    printf("%lld\n", (long long)run(a, LIMIT, 1));
    printf("%lld\n", (long long)run(a, LIMIT, 2));
  }
#ifdef PHASES
  printf("%lld %lld\n", (long long)marking, (long long)counting);
#endif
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

```c packed.kernel.c
#include <stdint.h>
#include <string.h>

// Wide masks start at a byte boundary and need not be word aligned.
static inline void merge(uint8_t *p, uint64_t mask) {
  uint64_t word;
  memcpy(&word, p, sizeof(word));
  word |= mask;
  memcpy(p, &word, sizeof(word));
}

static inline void mark(uint64_t *a, int64_t i) {
  a[i >> 6] |= UINT64_C(1) << (i & 63);
}

int64_t sieve(uint8_t *bytes, int64_t n) {
  uint64_t *a = (uint64_t *)bytes;
  int64_t count = 0;
  for (int64_t i = 2; i <= n; ++i) {
    uint64_t hits = ~a[i >> 6] & (UINT64_MAX << (i & 63));
    while (!hits) {
      i = (i | 63) + 1;
      if (i > n) return count;
      hits = ~a[i >> 6];
    }
    i = (i & -64) + __builtin_ctzll(hits);
    if (i > n) return count;
#ifdef TRIANGLE
    if (i > 3037000499 || n < i * i) {
#else
    if (n < i + i) {
#endif
      int64_t w = i >> 6;
#ifdef PHASES
      extern void start_count(void);
      start_count();
#endif
      int64_t ones = __builtin_popcountll(a[w++] >> (i & 63));
      for (; w <= (n >> 6); ++w) ones += __builtin_popcountll(a[w]);
      return count + (n + 1 - i) - ones;
    }
    ++count;
#ifdef TRIANGLE
    int64_t j = i * i, step = i == 2 ? i : 2 * i;
#else
    int64_t j = i + i, step = i;
#endif
    if (step <= 56) {
      uint64_t pattern = 0;
      int delta = 0;
      for (; delta <= 56; delta += step) pattern |= UINT64_C(1) << delta;
      for (; j + 63 <= n; j += delta) {
        merge(bytes + (j >> 3), pattern << (j & 7));
      }
    }
    for (; j <= n - step; j += 2 * step) {
      mark(a, j);
      mark(a, j + step);
    }
    if (j <= n) mark(a, j);
  }
  return count;
}
```

```asm packed.arm64.S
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
  mov x4, #-1
  mov x5, #1
  sub x6, x1, #63
#ifdef TRIANGLE
  mov w15, #0xf333
  movk w15, #0xb504, lsl #16
#endif
1:
  cmp x2, x1
  b.gt 10f
  lsr x7, x2, #6
  ldr x8, [x0, x7, lsl #3]
  lsl x9, x4, x2
  and x2, x2, #-64
  bics x8, x9, x8
  b.ne 3f
2:
  add x2, x2, #64
  cmp x2, x1
  b.gt 10f
  lsr x7, x2, #6
  ldr x8, [x0, x7, lsl #3]
  mvn x8, x8
  cbz x8, 2b
3:
  rbit x8, x8
  clz x8, x8
  add x2, x2, x8
  subs x7, x1, x2
  b.lt 10f
#ifdef TRIANGLE
  cmp x2, x15
  b.gt 11f
  mul x9, x2, x2
  cmp x9, x1
  b.gt 11f
  add x3, x3, #1
  cmp x2, #2
  lsl x8, x2, #1
  csel x16, x2, x8, eq
  sub x7, x1, x16
  lsl x8, x16, #1
#define STEP x16
#else
  lsl x8, x2, #1
  cmp x8, x1
  b.gt 11f
  add x3, x3, #1
  mov x9, x8
#define STEP x2
#endif
  cmp STEP, #56
  b.gt 6f
  mov x10, #0
  mov x11, #0
4:
  lsl x12, x5, x10
  orr x11, x11, x12
  add x10, x10, STEP
  cmp x10, #56
  b.le 4b
  cmp x9, x6
  b.gt 6f
5:
  lsr x12, x9, #3
  ldr x13, [x0, x12]
  and x14, x9, #7
  lsl x14, x11, x14
  orr x13, x13, x14
  str x13, [x0, x12]
  add x9, x9, x10
  cmp x9, x6
  b.le 5b
6:
  cmp x9, x7
  b.gt 8f
7:
  lsr x10, x9, #6
  add x11, x9, STEP
  ldr x12, [x0, x10, lsl #3]
  lsl x13, x5, x9
  orr x12, x12, x13
  str x12, [x0, x10, lsl #3]
  lsr x10, x11, #6
  ldr x12, [x0, x10, lsl #3]
  lsl x13, x5, x11
  add x9, x9, x8
  orr x12, x12, x13
  str x12, [x0, x10, lsl #3]
  cmp x9, x7
  b.le 7b
8:
  cmp x9, x1
  b.gt 9f
  lsr x10, x9, #6
  ldr x12, [x0, x10, lsl #3]
  lsl x13, x5, x9
  orr x12, x12, x13
  str x12, [x0, x10, lsl #3]
9:
  add x2, x2, #1
  b 1b
10:
  mov x0, x3
  ret
11:
  add x3, x3, x7
  add x3, x3, #1
  lsr x7, x2, #6
  ldr x8, [x0, x7, lsl #3]
  lsr x8, x8, x2
  fmov d0, x8
  cnt v0.8b, v0.8b
  addv b0, v0.8b
  umov w9, v0.b[0]
  sub x3, x3, x9
  add x7, x7, #1
  lsr x10, x1, #6
  cmp x7, x10
  b.ge 13f
12:
  lsl x11, x7, #3
  ldr q0, [x0, x11]
  add x7, x7, #2
  cnt v0.16b, v0.16b
  addv b0, v0.16b
  umov w9, v0.b[0]
  sub x3, x3, x9
  cmp x7, x10
  b.lt 12b
13:
  b.gt 10b
  ldr d0, [x0, x7, lsl #3]
  cnt v0.8b, v0.8b
  addv b0, v0.8b
  umov w9, v0.b[0]
  sub x0, x3, x9
  ret
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
```

```asm packed.x64.S
.text
.p2align 4
.globl sieve
sieve:
  push %rbx
  push %r12
  push %r13
#ifdef TRIANGLE
  push %r14
#endif
  xor %eax, %eax
  mov $2, %ecx
1:
  cmp %rsi, %rcx
  jg 10f
  mov %rcx, %r8
  shr $6, %r8
  mov (%rdi,%r8,8), %rdx
  not %rdx
  mov $-1, %r9
  shl %cl, %r9
  and $-64, %rcx
  and %r9, %rdx
  jnz 3f
2:
  add $64, %rcx
  cmp %rsi, %rcx
  jg 10f
  inc %r8
  mov (%rdi,%r8,8), %rdx
  xor $-1, %rdx
  jz 2b
3:
  bsf %rdx, %rdx
  add %rdx, %rcx
  mov %rsi, %r9
  sub %rcx, %r9
  jl 10f
#ifdef TRIANGLE
  mov %rcx, %rdx
  imul %rcx, %rdx
  jo 11f
  cmp %rsi, %rdx
  jg 11f
  inc %rax
  mov %rcx, %r14
  lea (%rcx,%rcx), %rbx
  cmp $2, %rcx
  cmove %rcx, %rbx
  mov %rsi, %r9
  sub %rbx, %r9
  lea (%rbx,%rbx), %r8
#else
  lea (%rcx,%rcx), %r8
  cmp %rsi, %r8
  jg 11f
  inc %rax
  mov %r8, %rdx
  mov %rcx, %rbx
#endif
  cmp $56, %rbx
  jg 6f
  xor %r10d, %r10d
  xor %r11d, %r11d
4:
  bts %r10, %r11
  add %rbx, %r10
  cmp $56, %r10
  jle 4b
  lea -63(%rsi), %r12
  cmp %r12, %rdx
  jg 6f
5:
  mov %rdx, %r13
  mov %edx, %ecx
  and $7, %ecx
  shr $3, %r13
  mov %r11, %r8
  shl %cl, %r8
  or %r8, (%rdi,%r13)
  add %r10, %rdx
  cmp %r12, %rdx
  jle 5b
  lea (%rbx,%rbx), %r8
6:
  cmp %r9, %rdx
  jg 8f
7:
  mov %rdx, %r10
  shr $6, %r10
  lea (%rdx,%rbx), %rcx
  mov (%rdi,%r10,8), %r11
  bts %rdx, %r11
  mov %r11, (%rdi,%r10,8)
  mov %rcx, %r10
  shr $6, %r10
  mov (%rdi,%r10,8), %r11
  bts %rcx, %r11
  mov %r11, (%rdi,%r10,8)
  add %r8, %rdx
  cmp %r9, %rdx
  jle 7b
8:
  cmp %rsi, %rdx
  jg 9f
  mov %rdx, %r10
  shr $6, %r10
  mov (%rdi,%r10,8), %r11
  bts %rdx, %r11
  mov %r11, (%rdi,%r10,8)
9:
#ifdef TRIANGLE
  lea 1(%r14), %rcx
#else
  lea 1(%rbx), %rcx
#endif
  jmp 1b
10:
#ifdef TRIANGLE
  pop %r14
#endif
  pop %r13
  pop %r12
  pop %rbx
  ret
11:
#ifdef PHASES
  push %r9
  push %rsi
  push %rdi
  push %rcx
  push %rax
  call start_count
  pop %rax
  pop %rcx
  pop %rdi
  pop %rsi
  pop %r9
#endif
  lea 1(%rax,%r9), %rax
  shr $6, %rsi
  mov $0x5555555555555555, %r9
  mov $0x3333333333333333, %r10
  mov $0x0f0f0f0f0f0f0f0f, %r11
  mov $0x0101010101010101, %r12
  mov %rcx, %r8
  shr $6, %r8
  mov (%rdi,%r8,8), %rdx
  shr %cl, %rdx
  jmp 13f
12:
  mov (%rdi,%r8,8), %rdx
13:
  mov %rdx, %rcx
  shr %rcx
  and %r9, %rcx
  sub %rcx, %rdx
  mov %rdx, %rcx
  shr $2, %rcx
  and %r10, %rdx
  and %r10, %rcx
  add %rcx, %rdx
  mov %rdx, %rcx
  shr $4, %rcx
  add %rcx, %rdx
  and %r11, %rdx
  imul %r12, %rdx
  shr $56, %rdx
  sub %rdx, %rax
  inc %r8
  cmp %rsi, %r8
  jle 12b
  jmp 10b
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

The recursive, level and grouped readers are retained. `FOLD` uses the
same arena, stores and links as `GROUPS`. Every subtree of a given height
has the same sum, so the first child of each level determines how many
times to apply the parent rule. The caller still constructs and retains
every node. Separate translation units without LTO keep the allocation,
construction and call observable to the reader.

```c tree.h
#include <stdint.h>
typedef struct node {
  uintptr_t tag;
  struct node *left, *right;
} Tree;
#ifdef LAYERS
Tree *make(int64_t depth, Tree *base);
#else
Tree *make(int64_t depth, Tree **cursor);
#endif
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
#ifdef LAYERS
  Tree *kept = make(MOST, arena);
  Tree *next = kept + 1;
#else
  Tree *next = arena;
  Tree *kept = make(MOST, &next);
#endif
  for (int d = 4; d <= MOST; d += 4) {
    int64_t sum = 0;
    for (int i = 0; i < 1 << (MOST - d + EXTRA); i++) {
#ifdef LAYERS
      sum += count(make(d, next));
#else
      Tree *p = next;
      sum += count(make(d, &p));
#endif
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

### Level order

Also compile the same caller and both kernels below with `-DLAYERS`,
then with `-DLAYERS -DGROUPS`. Each complete subtree has either two
non-null children or two null children, so the first field alone tells
which. Write all nodes, including both fields and the zero tag, before
reading any. Visit every node in descending address order. The lowest
child seen so far sets the end of the walk. The group variant takes out
the root and visits the remaining nodes in pairs. Every pair has the
same parent. Neither kernel can inspect the loop bounds in its caller.

```c layers.kernel.c
#include "tree.h"

Tree *make(int64_t depth, Tree *base) {
  int64_t leaves = 1LL << depth;
  for (int64_t i = 0; i < leaves; ++i) base[i] = (Tree){0, 0, 0};
  Tree *p = base + leaves;
  for (int64_t j = 0; j < leaves - 1; ++j) {
    p[j] = (Tree){0, base + 2 * j, base + 2 * j + 1};
  }
  return base + (2 * leaves - 2);
}

int64_t count(const Tree *tree) {
#ifdef FOLD
  int64_t value = 1;
  while ((tree = tree->left)) value = value * 2 + 1;
  return value;
#elif defined(GROUPS)
  const Tree *first = tree->left;
  if (!first) return 1;
  int64_t n = 1;
  do {
    const Tree *a = tree[-1].left, *b = tree[-2].left;
    if (a) first = a;
    if (b) first = b;
    n += 2;
    tree -= 2;
  } while (tree != first);
  return n;
#else
  const Tree *first = tree;
  int64_t n = 0;
  for (;;) {
    if (tree->left) first = tree->left;
    ++n;
    if (tree == first) return n;
    --tree;
  }
#endif
}
```

```asm layers.arm64.S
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
  mov x2, #1
  mov x3, #24
  lsl x2, x2, x0
  madd x4, x2, x3, x1
  mov x0, x1
1:
  stp xzr, xzr, [x0]
  str xzr, [x0, #16]
  add x0, x0, #24
  cmp x0, x4
  b.ne 1b
  sub x0, x0, #24
  cmp x0, x1
  b.eq 3f
2:
  stp xzr, x1, [x0, #24]
  add x4, x1, #24
  str x4, [x0, #40]
  add x0, x0, #24
  add x1, x1, #48
  cmp x0, x1
  b.ne 2b
3:
  ret

.p2align 4
.globl COUNT
COUNT:
#ifdef FOLD
  mov x1, x0
  mov x0, #1
  ldr x1, [x1, #8]
  cbz x1, 2f
1:
  ldr x1, [x1, #8]
  add x0, x0, x0
  add x0, x0, #1
  cbnz x1, 1b
2:
  ret
#elif defined(GROUPS)
  mov x1, x0
  ldr x2, [x0, #8]
  mov x0, #1
  cbz x2, 2f
1:
  ldur x3, [x1, #-16]
  ldur x4, [x1, #-40]
  sub x1, x1, #48
  cmp x3, #0
  csel x2, x3, x2, ne
  cmp x4, #0
  csel x2, x4, x2, ne
  add x0, x0, #2
  cmp x1, x2
  b.ne 1b
2:
  ret
#else
  mov x1, x0
  mov x2, x0
  mov x0, #0
1:
  ldr x3, [x1, #8]
  cmp x3, #0
  csel x2, x3, x2, ne
  add x0, x0, #1
  cmp x1, x2
  sub x1, x1, #24
  b.ne 1b
  ret
#endif
```

```asm layers.x64.S
.text
.p2align 4
.globl make
make:
  mov %edi, %ecx
  mov $24, %edx
  shl %cl, %rdx
  add %rsi, %rdx
  mov %rsi, %rax
  pxor %xmm0, %xmm0
  xor %ecx, %ecx
1:
  movdqu %xmm0, (%rax)
  mov %rcx, 16(%rax)
  add $24, %rax
  cmp %rdx, %rax
  jne 1b
  sub $24, %rax
  cmp %rsi, %rax
  je 3f
2:
  mov %rcx, 24(%rax)
  mov %rsi, 32(%rax)
  lea 24(%rsi), %rdx
  mov %rdx, 40(%rax)
  add $24, %rax
  add $48, %rsi
  cmp %rsi, %rax
  jne 2b
3:
  ret

.p2align 4
.globl count
count:
#ifdef FOLD
  mov $1, %eax
  mov 8(%rdi), %rdi
  test %rdi, %rdi
  je 2f
1:
  mov 8(%rdi), %rdi
  lea 1(%rax,%rax), %rax
  test %rdi, %rdi
  jne 1b
2:
  ret
.section .note.GNU-stack,"",@progbits
#elif defined(GROUPS)
  mov 8(%rdi), %rdx
  mov $1, %eax
  test %rdx, %rdx
  je 2f
1:
  mov -16(%rdi), %rcx
  mov -40(%rdi), %rsi
  sub $48, %rdi
  test %rcx, %rcx
  cmovne %rcx, %rdx
  test %rsi, %rsi
  cmovne %rsi, %rdx
  add $2, %rax
  cmp %rdx, %rdi
  jne 1b
2:
  ret
.section .note.GNU-stack,"",@progbits
#else
  mov %rdi, %rdx
  xor %eax, %eax
1:
  mov 8(%rdi), %rcx
  test %rcx, %rcx
  cmovne %rcx, %rdx
  inc %rax
  cmp %rdx, %rdi
  lea -24(%rdi), %rdi
  jne 1b
  ret
.section .note.GNU-stack,"",@progbits
#endif
```
