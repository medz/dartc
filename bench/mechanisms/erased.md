# Lists behind Object

A function gets an `Object` that is a list of integers, a list of doubles or
null. It [tests](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L17796) for the first and adds up its
elements (`test`), or [casts](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L17872) it to a list of numbers, whose elements are
of either type (`cast`), and takes the length of a list that may be missing.

The hundred integers 0 to 99 add up to 4,950, and so do as many doubles. Of
four rounds one has each of the lists and two have none. A test gives
4,950 + 100 for one round, a cast 2(4,950 + 100) for two.

A list in the C names the type of its elements, which an access to a list of
numbers reads for each element.

## Native measurements

At [955f2e09c](https://github.com/medz/dartc/commit/955f2e09c) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `test 20000000` | 307 M | 224 M | 1.37 | 82 ms | 103 ms | 0.80 |
| `cast 20000000` | 1644 M | 1729 M | 0.95 | 456 ms | 329 ms | 1.39 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 1.2 / 1.2 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 20,756 / 1,460 | 22,112 / 1,260 | 24,256 / 1,160 |
| File | 66,057 / 33,984 | 35,728 / 70,904 | 37,480 / 16,288 |

The loop of `test` adds eight numbers at a time, as that of the C and the
assembly does. Around it, dartc compares the texts `args[0]` and `'test'` in every
round, where the C is given the answer. With that answer kept in a variable, `test`
takes 237 M cycles on macOS, 1.06 of the C.

The list of `cast` can hold integers or doubles. dartc asks for that once before
the loop, and the loop has a part for a sum that is still an integer and one for a
double, which are shorter than one loop that asks for the kind of its sum. When it
asked for each element, `cast` took 4,000 M cycles. On Linux, `cast`
takes 125 ms (C 179 ms) if all lists hold integers and 475 ms (C 436 ms) if all
hold doubles. What remains there comes only where the two take turns.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `test 20000000` | 222 M | 213 M | 0.96 | 106 ms | 59.8 ms | 0.57 |
| `cast 20000000` | 1746 M | 951 M | 0.54 | 336 ms | 266 ms | 0.79 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 1,460 / 1,276 | 1,260 / 996 | 1,160 / 945 |
| File | 33,992 / 33,960 | 70,904 / 70,896 | 16,288 / 16,192 |

The assembly of `test` is the loop of clang, which GCC does not make. For `cast`
it asks for the class once and has a loop for each. The sum of the doubles keeps
its order, one addition after the other, since another could round otherwise.

## Program and expected output

```dart program.dart
// Arguments: test 20000000
// Arguments: cast 20000000

int test(Object? value) {
  var total = 0;
  if (value is List<int>) {
    for (var i = 0; i < value.length; i++) {
      total += value[i];
    }
    total += value.length;
  }
  return total;
}

int cast(Object? value) {
  final numbers = value as List<num>?;
  num total = numbers?.length ?? 0;
  if (numbers != null) {
    for (var i = 0; i < numbers.length; i++) {
      total += numbers[i];
    }
  }
  return total.toInt();
}

void main(List<String> args) {
  final rounds = int.parse(args[1]);
  final List<Object?> values = [
    [for (var i = 0; i < 100; i++) i],
    null,
    [for (var i = 0; i < 100; i++) i.toDouble()],
    null,
  ];
  var total = 0;
  for (var round = 0; round < rounds; round++) {
    final value = values[round & 3];
    total += args[0] == 'test' ? test(value) : cast(value);
  }
  print(total);
}
```

```text stdout.test
25250000000
```

```text stdout.cast
50500000000
```

## Common native caller

```c caller.c
#include "caller.h"
typedef struct List { int64_t class, length; union { int64_t i; double d; } values[]; } List;
extern int64_t run(List *const *, int64_t, bool);
static List *list(Heap *heap, int64_t class) {
  List *list = take(heap, sizeof(List) + 100 * sizeof(int64_t));
  list->class = class;
  list->length = 100;
  for (int64_t i = 0; i < 100; i++) {
    if (class) list->values[i].d = i;
    else list->values[i].i = i;
  }
  return list;
}
int main(int argc, char **argv) {
  Heap heap = reserve();
  List *values[4] = {list(&heap, 0), NULL, list(&heap, 1), NULL};
  long long total = run(values, input(argv[2]), argv[1][0] == 't');
  printf("%lld\n", total);
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
enum { INTEGERS, DOUBLES };
typedef struct List { int64_t class, length; union { int64_t i; double d; } values[]; } List;
static __attribute__((noinline)) int64_t test(const List *value) {
  int64_t total = 0;
  if (value && value->class == INTEGERS) {
    for (int64_t i = 0; i < value->length; i++) total += value->values[i].i;
    total += value->length;
  }
  return total;
}
/* A sum is a double from the first element that is one. */
static __attribute__((noinline)) int64_t cast(const List *value) {
  if (!value) return 0;
  if (value->class != INTEGERS && value->class != DOUBLES) outside();
  int64_t total = value->length;
  double sum = 0;
  bool is_double = false;
  for (int64_t i = 0; i < value->length; i++) {
    if (value->class == INTEGERS && !is_double) {
      total += value->values[i].i;
    } else {
      if (!is_double) sum = total;
      is_double = true;
      sum += value->class == INTEGERS ? value->values[i].i : value->values[i].d;
    }
  }
  return is_double ? (int64_t)sum : total;
}
int64_t run(List *const *values, int64_t rounds, bool tests) {
  int64_t total = 0;
  for (int64_t round = 0; round < rounds; round++) {
    const List *value = values[round & 3];
    total += tests ? test(value) : cast(value);
  }
  return total;
}
```

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
Loutside:
  bl NAME(outside)
/* x0 is the list or zero, and the result. A list has its class, which is zero
   for integers and one for doubles, its length and its values. */
Ltest:
  cbz x0, 1f
  ldr x8, [x0]
  mov x9, x0
  mov x0, #0
  cbnz x8, 1f
  ldr x0, [x9, #8]
  add x9, x9, #16
  mov x8, x0
/* Adds the x8 integers at x9 to x0. */
Lintegers:
  subs x8, x8, #8
  b.lo 3f
  movi v0.2d, #0
  movi v1.2d, #0
  movi v2.2d, #0
  movi v3.2d, #0
2:
  ldp q4, q5, [x9], #32
  ldp q6, q7, [x9], #32
  add v0.2d, v0.2d, v4.2d
  add v1.2d, v1.2d, v5.2d
  add v2.2d, v2.2d, v6.2d
  add v3.2d, v3.2d, v7.2d
  subs x8, x8, #8
  b.hs 2b
  add v0.2d, v0.2d, v1.2d
  add v2.2d, v2.2d, v3.2d
  add v0.2d, v0.2d, v2.2d
  addp d0, v0.2d
  fmov x10, d0
  add x0, x0, x10
3:
  adds x8, x8, #8
  b.eq 1f
4:
  ldr x10, [x9], #8
  add x0, x0, x10
  subs x8, x8, #1
  b.ne 4b
1:
  ret
/* The length, an integer, comes before the numbers. The order of the doubles
   stays, as another could round otherwise. */
Lcast:
  cbz x0, 1b
  ldp x10, x8, [x0]
  add x9, x0, #16
  mov x0, x8
  cbz x10, Lintegers
  cmp x10, #1
  b.ne Loutside
  cbz x8, 1b
  scvtf d0, x8
5:
  ldr d1, [x9], #8
  fadd d0, d0, d1
  subs x8, x8, #1
  b.ne 5b
  fcvtzs x0, d0
  ret
.globl NAME(run)
NAME(run):
  stp x29, x30, [sp, #-16]!
  mov x29, sp
  mov x3, x0
  mov x4, x1
  mov x5, #0
  mov x6, #0
  adr x7, Ltest
  adr x8, Lcast
  cmp w2, #0
  csel x7, x7, x8, ne
  cmp x4, #0
  b.le 7f
6:
  and x8, x5, #3
  ldr x0, [x3, x8, lsl #3]
  blr x7
  add x6, x6, x0
  add x5, x5, #1
  cmp x5, x4
  b.ne 6b
7:
  mov x0, x6
  ldp x29, x30, [sp], #16
  ret
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
/* rdi is the list or zero, and rax the result. A list has its class, which is
   zero for integers and one for doubles, its length and its values. */
.Ltest:
  xor %eax, %eax
  test %rdi, %rdi
  je 1f
  cmpq $0, (%rdi)
  jne 1f
  mov 8(%rdi), %rax
  add $16, %rdi
  mov %rax, %rcx
/* Adds the rcx integers at rdi to rax. */
.Lintegers:
  sub $8, %rcx
  jb 3f
  pxor %xmm0, %xmm0
  pxor %xmm1, %xmm1
.p2align 4
2:
  movdqu (%rdi), %xmm2
  movdqu 16(%rdi), %xmm3
  movdqu 32(%rdi), %xmm4
  movdqu 48(%rdi), %xmm5
  paddq %xmm2, %xmm0
  paddq %xmm3, %xmm1
  paddq %xmm4, %xmm0
  paddq %xmm5, %xmm1
  add $64, %rdi
  sub $8, %rcx
  jae 2b
  paddq %xmm1, %xmm0
  movq %xmm0, %rdx
  psrldq $8, %xmm0
  add %rdx, %rax
  movq %xmm0, %rdx
  add %rdx, %rax
3:
  add $8, %rcx
  je 1f
4:
  add (%rdi), %rax
  add $8, %rdi
  dec %rcx
  jne 4b
1:
  ret
/* The length, an integer, comes before the numbers. The order of the doubles
   stays, as another could round otherwise. */
.p2align 4
.Lcast:
  xor %eax, %eax
  test %rdi, %rdi
  je 1b
  mov (%rdi), %rdx
  mov 8(%rdi), %rax
  add $16, %rdi
  mov %rax, %rcx
  test %rdx, %rdx
  je .Lintegers
  cmp $1, %rdx
  jne outside
  test %rcx, %rcx
  je 1b
  cvtsi2sd %rcx, %xmm0
5:
  addsd (%rdi), %xmm0
  add $8, %rdi
  dec %rcx
  jne 5b
  cvttsd2si %xmm0, %rax
  ret
.p2align 4
.globl NAME(run)
NAME(run):
  push %rbx
  push %rbp
  push %r12
  push %r13
  push %r14
  mov %rdi, %rbx
  mov %rsi, %rbp
  xor %r12d, %r12d
  xor %r13d, %r13d
  lea .Ltest(%rip), %r14
  lea .Lcast(%rip), %rax
  test %dl, %dl
  cmove %rax, %r14
  test %rbp, %rbp
  jle 7f
6:
  mov %r12, %rax
  and $3, %eax
  mov (%rbx,%rax,8), %rdi
  call *%r14
  add %rax, %r13
  inc %r12
  cmp %rbp, %r12
  jne 6b
7:
  mov %r13, %rax
  pop %r14
  pop %r13
  pop %r12
  pop %rbp
  pop %rbx
  ret
```
