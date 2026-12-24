# Numbers of either type

Two lists of `num` hold the numbers 0 to 999, some as `int` and some as
`double`. [Numbers are equal by their value](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/num.dart#L18-L47),
and [equal ones have equal hashes](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/num.dart#L49-L56).
The second list has half more for each odd multiple of five, which leaves 900
equal pairs in each round (`equal`). A map with the numbers of the first list
as its keys has as many of the second (`keys`).

A number in the C is a word and the type of it. An `int` equals a `double` if
the conversion of either gives the other. The hash of a whole `double` is that
of the `int`. The map is [the common table](table.h).

## Native measurements

At [68fde7942](https://github.com/medz/dartc/commit/68fde7942) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `equal 100000` | 450 M | 402 M | 1.12 | 124 ms | 181 ms | 0.69 |
| `keys 50000` | 564 M | 454 M | 1.24 | 152 ms | 176 ms | 0.86 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 1.7 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 24,032 / 2,408 | 25,376 / 2,968 | 28,352 / 3,006 |
| File | 66,057 / 34,160 | 39,824 / 71,008 | 41,896 / 16,384 |

An element of the list is a word and the type of it, as in the C. A lookup is a
call, which the C has in its loop. Both hash the key there, and dartc also
compares the bits of the hash that a cell holds before it reads the entry. A
barrier in the C keeps every round of `equal`.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `equal 100000` | 403 M | 293 M | 0.73 | 184 ms | 82.1 ms | 0.45 |
| `keys 50000` | 451 M | 377 M | 0.84 | 176 ms | 105 ms | 0.60 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 2,408 / 2,220 | 2,968 / 2,712 | 3,006 / 2,721 |
| File | 34,152 / 34,168 | 71,016 / 71,024 | 16,392 / 16,392 |

The assembly replaces the comparisons and shares the map. It compares two
numbers of one type first, and converts in registers. The C goes through the
type for each and through memory for the bits of a `double`.

## Program and expected output

```dart program.dart
// Arguments: equal 100000
// Arguments: keys 50000

int equal(List<num> a, List<num> b) {
  var count = 0;
  for (var i = 0; i < a.length; i++) {
    if (a[i] == b[i]) count++;
  }
  return count;
}

int found(Map<num, int> map, List<num> keys) {
  var count = 0;
  for (var i = 0; i < keys.length; i++) {
    if (map[keys[i]] != null) count++;
  }
  return count;
}

void main(List<String> args) {
  final rounds = int.parse(args[1]);
  final a = <num>[for (var i = 0; i < 1000; i++) i % 3 == 0 ? i : i.toDouble()];
  final b = <num>[
    for (var i = 0; i < 1000; i++) i.isEven ? i : i + (i % 5 == 0 ? 0.5 : 0.0),
  ];
  final map = {for (final (i, key) in a.indexed) key: i};
  var total = 0;
  for (var round = 0; round < rounds; round++) {
    total += args[0] == 'equal' ? equal(a, b) : found(map, b);
  }
  print(total);
}
```

```text stdout.equal
90000000
```

```text stdout.keys
45000000
```

## Common native caller

```c caller.c
#include "caller.h"
typedef struct Number { int64_t is_double; union { int64_t i; double d; }; } Number;
extern int64_t run(Heap *, const Number *, const Number *, int64_t, int64_t, bool);
int main(int argc, char **argv) {
  Heap heap = reserve();
  Number a[1000], b[1000];
  for (int64_t i = 0; i < 1000; i++) {
    a[i] = i % 3 == 0 ? (Number){0, .i = i} : (Number){1, .d = i};
    b[i] = i % 2 == 0 ? (Number){0, .i = i}
                      : (Number){1, .d = i + (i % 5 == 0 ? 0.5 : 0)};
  }
  long long total = run(&heap, a, b, 1000, input(argv[2]), argv[1][0] == 'k');
  printf("%lld\n", total);
  return 0;
}
```

## C

```c kernel.c
#include "table.h"
typedef struct Number { int64_t is_double; union { int64_t i; double d; }; } Number;
/* Whether `d` is a whole number that an int64_t can hold. */
static bool whole(double d) {
  return d >= -0x1p63 && d < 0x1p63 && (double)(int64_t)d == d;
}
static bool same(const Number *a, const Number *b) {
  if (a->is_double != b->is_double) {
    double d = a->is_double ? a->d : b->d;
    return whole(d) && (int64_t)d == (a->is_double ? b->i : a->i);
  }
  return a->is_double ? a->d == b->d : a->i == b->i;
}
static uint64_t number_hash(int64_t key) {
  const Number *n = (const Number *)key;
  return n->is_double && whole(n->d) ? (uint64_t)(int64_t)n->d : (uint64_t)n->i;
}
static bool number_same(int64_t a, int64_t b) {
  return same((const Number *)a, (const Number *)b);
}
static const Keys numbers = {number_hash, number_same};
HOT int64_t equal(
    const Number *a, const Number *b, int64_t n) {
  /* Without this, the rounds after the first are the result of the first. */
  __asm__ volatile("" ::: "memory");
  int64_t count = 0;
  for (int64_t i = 0; i < n; i++) count += same(&a[i], &b[i]);
  return count;
}
HOT int64_t found(
    const Table *map, const Number *keys, int64_t n) {
  int64_t count = 0;
  for (int64_t i = 0; i < n; i++)
    count += lookup(map, (int64_t)&keys[i], numbers) != NULL;
  return count;
}
int64_t run(Heap *heap, const Number *a, const Number *b, int64_t n,
            int64_t rounds, bool keyed) {
  Table map = new_table(heap);
  for (int64_t i = 0; i < n; i++) insert(heap, &map, (int64_t)&a[i], i, numbers);
  int64_t total = 0;
  for (int64_t round = 0; round < rounds; round++)
    total += keyed ? found(&map, b, n) : equal(a, b, n);
  return total;
}
```

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
/* A number has its type, which is zero for an integer, and its value. x9 is
   the greatest integer. A double at or above 2^63 converts to it, and no
   double equals it. */
.globl NAME(equal)
NAME(equal):
  mov x8, x0
  mov x0, #0
  mov x9, #0x7fffffffffffffff
  cmp x2, #0
  b.le 4f
1:
  ldp x10, x11, [x8], #16
  ldp x12, x13, [x1], #16
  cmp x10, x12
  b.ne 3f
  cbnz x10, 2f
  cmp x11, x13
  cinc x0, x0, eq
  subs x2, x2, #1
  b.ne 1b
  ret
2:
  fmov d0, x11
  fmov d1, x13
  fcmp d0, d1
  cinc x0, x0, eq
  subs x2, x2, #1
  b.ne 1b
  ret
3:
  cmp x10, #0
  csel x14, x11, x13, eq
  csel x15, x13, x11, eq
  fmov d0, x15
  fcvtzs x15, d0
  scvtf d1, x15
  fcmp d0, d1
  ccmp x15, x14, #0, eq
  ccmp x15, x9, #4, eq
  cinc x0, x0, ne
  subs x2, x2, #1
  b.ne 1b
4:
  ret
/* x3 to x6 are the entries, counted from one, the slots, the shift and the
   mask. x10 and x11 are the type and the value of a key. x12 is the integer
   that equals it if x13 says that there is one, and d0 is the double. */
.globl NAME(found)
NAME(found):
  ldp x3, x4, [x0]
  ldr x6, [x0, #24]
  ldr w5, [x0, #32]
  sub x3, x3, #16
  lsl x6, x6, #1
  sub x6, x6, #1
  movz x7, #0x7c15
  movk x7, #0x7f4a, lsl #16
  movk x7, #0x79b9, lsl #32
  movk x7, #0x9e37, lsl #48
  mov x9, #0x7fffffffffffffff
  mov x0, #0
  cmp x2, #0
  b.le 7f
1:
  ldp x10, x11, [x1], #16
  mov x12, x11
  mov w13, #1
  cbz x10, 2f
  fmov d0, x11
  fcvtzs x14, d0
  scvtf d1, x14
  fcmp d0, d1
  ccmp x14, x9, #4, eq
  csel x12, x14, x11, ne
  cset w13, ne
2:
  mul x14, x12, x7
  lsr x14, x14, x5
3:
  ldr w15, [x4, x14, lsl #2]
  cbz w15, 6f
  add x15, x3, x15, lsl #4
  ldr x15, [x15]
  add x14, x14, #1
  and x14, x14, x6
  ldp x16, x17, [x15]
  cbnz x16, 4f
  cmp x17, x12
  ccmp w13, #0, #4, eq
  b.eq 3b
  b 5f
4:
  fmov d1, x17
  cbz x10, 8f
  fcmp d0, d1
  b.ne 3b
5:
  add x0, x0, #1
6:
  subs x2, x2, #1
  b.ne 1b
7:
  ret
8:
  fcvtzs x17, d1
  scvtf d2, x17
  fcmp d1, d2
  ccmp x17, x12, #0, eq
  ccmp x17, x9, #4, eq
  b.eq 3b
  b 5b
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
/* A number has its type, which is zero for an integer, and its value. A
   double that no integer equals converts to the least one, which only -2^63
   equals. */
.globl NAME(equal)
NAME(equal):
  xor %eax, %eax
  test %rdx, %rdx
  jle 4f
.p2align 4
1:
  mov (%rdi), %rcx
  xor %r9d, %r9d
  cmp (%rsi), %rcx
  jne 3f
  test %rcx, %rcx
  jne 2f
  mov 8(%rdi), %r8
  cmp 8(%rsi), %r8
  sete %r9b
  add %r9, %rax
  add $16, %rdi
  add $16, %rsi
  dec %rdx
  jne 1b
  ret
2:
  movsd 8(%rdi), %xmm0
  xor %r8d, %r8d
  ucomisd 8(%rsi), %xmm0
  setnp %r8b
  sete %r9b
  and %r8, %r9
  add %r9, %rax
  add $16, %rdi
  add $16, %rsi
  dec %rdx
  jne 1b
  ret
3:
  mov 8(%rdi), %r8
  mov 8(%rsi), %r10
  test %rcx, %rcx
  mov %r8, %r11
  cmovne %r10, %r8
  cmovne %r11, %r10
  movq %r10, %xmm0
  cvttsd2si %xmm0, %r10
  pxor %xmm1, %xmm1
  cvtsi2sd %r10, %xmm1
  cmp %r8, %r10
  sete %r9b
  xor %r8d, %r8d
  ucomisd %xmm1, %xmm0
  setnp %r8b
  and %r8, %r9
  ucomisd %xmm1, %xmm0
  sete %r8b
  and %r8, %r9
  add %r9, %rax
  add $16, %rdi
  add $16, %rsi
  dec %rdx
  jne 1b
4:
  ret
/* r8 to r10 and cl are the entries, counted from one, the slots, the mask and
   the shift. xmm0 is a key that is a double, rbx the integer that equals it
   and ebp whether there is one. */
.p2align 4
.globl NAME(found)
NAME(found):
  push %rbx
  push %rbp
  push %r12
  push %r13
  push %r14
  mov (%rdi), %r8
  mov 8(%rdi), %r9
  mov 24(%rdi), %r10
  mov 32(%rdi), %ecx
  sub $16, %r8
  lea -1(%r10,%r10), %r10
  movabs $0x9e3779b97f4a7c15, %r11
  xor %eax, %eax
  test %rdx, %rdx
  jle 7f
.p2align 4
1:
  mov 8(%rsi), %rbx
  mov $1, %ebp
  cmpq $0, (%rsi)
  je 2f
  movq %rbx, %xmm0
  cvttsd2si %xmm0, %r12
  pxor %xmm1, %xmm1
  cvtsi2sd %r12, %xmm1
  xor %ebp, %ebp
  ucomisd %xmm1, %xmm0
  jne 2f
  jp 2f
  mov %r12, %rbx
  mov $1, %ebp
2:
  mov %rbx, %r12
  imul %r11, %r12
  shr %cl, %r12
3:
  mov (%r9,%r12,4), %r13d
  test %r13d, %r13d
  je 6f
  shl $4, %r13
  mov (%r8,%r13), %r13
  inc %r12
  and %r10, %r12
  cmpq $0, (%r13)
  jne 4f
  cmp %rbx, 8(%r13)
  jne 3b
  test %ebp, %ebp
  je 3b
  inc %rax
  jmp 6f
4:
  movsd 8(%r13), %xmm1
  cmpq $0, (%rsi)
  je 8f
  ucomisd %xmm1, %xmm0
  jne 3b
  jp 3b
5:
  inc %rax
6:
  add $16, %rsi
  dec %rdx
  jne 1b
7:
  pop %r14
  pop %r13
  pop %r12
  pop %rbp
  pop %rbx
  ret
8:
  cvttsd2si %xmm1, %r14
  pxor %xmm2, %xmm2
  cvtsi2sd %r14, %xmm2
  cmp %rbx, %r14
  jne 3b
  ucomisd %xmm2, %xmm1
  jne 3b
  jp 3b
  jmp 5b
```
