# Writes to a list by what is known of it

[A write to a list checks the value against the element type of the
list](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13360-L13363), which may be narrower than the
type of the variable. The list is a `List<Dog>` all along (`exact`), used as a
`List<Animal>` (`widened`), or one of two lists with different element types
that take turns (`varying`). [Two lists that exchange their
elements](covariant.md) are measured with a failing write.

Each round moves the elements of a list of 1,000 by one place. After a
multiple of 1,000 rounds they are where they were. The answer is the sum of
the weights 0 to 999.

The C has the numbers of the classes in the list, and an exact list has no
test. It looks at the length for each access.

## Native measurements

At [15e37814d](https://github.com/medz/dartc/commit/15e37814d) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `exact 100000` | 38.7 M | 39.5 M | 0.98 | 11.8 ms | 28.9 ms | 0.41 |
| `widened 100000` | 155 M | 158 M | 0.98 | 41.7 ms | 43.3 ms | 0.96 |
| `varying 100000` | 155 M | 158 M | 0.98 | 42.0 ms | 43.0 ms | 0.98 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 1.6 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 23,820 / 1,100 | 25,168 / 1,192 | 26,960 / 1,145 |
| File | 66,057 / 33,888 | 41,104 / 70,920 | 42,320 / 16,296 |

The C moves the references of `exact` with vectors, and dartc with
[one move](../../pub/dartc_optimize/lib/src/shifts.dart) of the system that goes
before the loop for ten elements or more. A wide loop took 62 M cycles on macOS,
since the elements of a list start in the middle of sixteen bytes there and those
of the C do not. GCC keeps a loop of single elements. dartc also
tells the collector once for each list. The checked loops do the same test for
each element as the C.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `exact 100000` | 41.8 M | 42.6 M | 1.02 | 29.6 ms | 10.2 ms | 0.34 |
| `widened 100000` | 161 M | 117 M | 0.73 | 43.6 ms | 31.3 ms | 0.72 |
| `varying 100000` | 160 M | 113 M | 0.71 | 43.8 ms | 30.1 ms | 0.69 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 1,100 / 992 | 1,192 / 1,028 | 1,145 / 1,003 |
| File | 33,880 / 33,832 | 70,920 / 70,872 | 16,296 / 16,192 |

The assembly of `exact` moves 64 bytes at a time, as clang does and GCC does
not. A checked loop looks at two elements at once and at the bounds once for the
list, since no write changes its length.

## Program and expected output

```dart program.dart
// Arguments: exact 100000
// Arguments: widened 100000
// Arguments: varying 100000

base class Animal(final int weight);

base class Dog(super.weight) extends Animal;

final class Puppy(super.weight) extends Dog;

void exact(List<Dog> dogs) {
  final first = dogs[0];
  for (var i = 1; i < dogs.length; i++) {
    dogs[i - 1] = dogs[i];
  }
  dogs[dogs.length - 1] = first;
}

void widened(List<Animal> animals) {
  final first = animals[0];
  for (var i = 1; i < animals.length; i++) {
    animals[i - 1] = animals[i];
  }
  animals[animals.length - 1] = first;
}

void main(List<String> args) {
  final kind = args[0], rounds = int.parse(args[1]);
  final dogs = <Dog>[
    for (var i = 0; i < 1000; i++) i.isEven ? Dog(i) : Puppy(i),
  ];
  final animals = <Animal>[...dogs];
  for (var round = 0; round < rounds; round++) {
    if (kind == 'exact') {
      exact(dogs);
    } else {
      widened(kind == 'widened' || round.isEven ? dogs : animals);
    }
  }
  print(dogs.fold<int>(0, (sum, dog) => sum + dog.weight));
}
```

```text stdout
499500
```

## Common native caller

```c caller.c
#include "caller.h"
typedef struct Animal { int64_t class, weight; } Animal;
typedef struct List { int64_t first, more, length; Animal **values; } List;
extern void run(List *, List *, int64_t, char);
int main(int argc, char **argv) {
  enum { ANIMAL, DOG, PUPPY };
  Heap heap = reserve();
  List dogs = {DOG, 1, 1000, take(&heap, 1000 * sizeof(Animal *))};
  List animals = {ANIMAL, 2, 1000, take(&heap, 1000 * sizeof(Animal *))};
  for (int64_t i = 0; i < 1000; i++) {
    Animal *dog = take(&heap, sizeof(Animal));
    *dog = (Animal){i & 1 ? PUPPY : DOG, i};
    dogs.values[i] = animals.values[i] = dog;
  }
  run(&dogs, &animals, input(argv[2]), argv[1][0]);
  int64_t total = 0;
  for (int64_t i = 0; i < 1000; i++) total += dogs.values[i]->weight;
  printf("%lld\n", (long long)total);
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
typedef struct Animal { int64_t class, weight; } Animal;
/* Accepts the classes from `first` to `first + more`. */
typedef struct List { int64_t first, more, length; Animal **values; } List;
static Animal *get(const List *list, int64_t index) {
  if ((uint64_t)index >= (uint64_t)list->length) outside();
  return list->values[index];
}
static void set(const List *list, int64_t index, Animal *value, bool exact) {
  if ((uint64_t)index >= (uint64_t)list->length) outside();
  if (!exact && (uint64_t)(value->class - list->first) > (uint64_t)list->more)
    outside();
  list->values[index] = value;
}
static __attribute__((always_inline)) inline void move(
    const List *list, bool exact) {
  Animal *first = get(list, 0);
  for (int64_t i = 1; i < list->length; i++)
    set(list, i - 1, get(list, i), exact);
  set(list, list->length - 1, first, exact);
}
static __attribute__((noinline)) void move_exact(const List *l) { move(l, true); }
static __attribute__((noinline)) void move_any(const List *l) { move(l, false); }
void run(List *dogs, List *animals, int64_t rounds, char kind) {
  for (int64_t round = 0; round < rounds; round++) {
    if (kind == 'e') move_exact(dogs);
    else move_any(kind == 'w' || (round & 1) == 0 ? dogs : animals);
  }
}
```

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
Loutside:
  bl NAME(outside)
/* x0 is the list. x4 is its length and x5 its values, x6 the first of them. */
Lmove_exact:
  ldp x4, x5, [x0, #16]
  cbz x4, Loutside
  ldr x6, [x5]
  sub x7, x4, #1
  subs x8, x7, #8
  b.lo 2f
1:
  ldur q0, [x5, #8]
  ldur q1, [x5, #24]
  ldur q2, [x5, #40]
  ldur q3, [x5, #56]
  stp q0, q1, [x5], #32
  stp q2, q3, [x5], #32
  subs x8, x8, #8
  b.hs 1b
2:
  ands x8, x7, #7
  b.eq 4f
3:
  ldr x9, [x5, #8]
  str x9, [x5], #8
  subs x8, x8, #1
  b.ne 3b
4:
  str x6, [x5]
  ret
/* x2 is the first class that the list accepts and x3 how many follow it. */
Lmove_any:
  ldp x4, x5, [x0, #16]
  ldp x2, x3, [x0]
  cbz x4, Loutside
  ldr x6, [x5]
  sub x7, x4, #1
  subs x8, x7, #2
  b.lo 2f
1:
  ldp x9, x10, [x5, #8]
  ldr x11, [x9]
  ldr x12, [x10]
  sub x11, x11, x2
  sub x12, x12, x2
  cmp x11, x3
  b.hi Loutside
  str x9, [x5], #8
  cmp x12, x3
  b.hi Loutside
  str x10, [x5], #8
  subs x8, x8, #2
  b.hs 1b
2:
  tbz x7, #0, 3f
  ldr x9, [x5, #8]
  ldr x11, [x9]
  sub x11, x11, x2
  cmp x11, x3
  b.hi Loutside
  str x9, [x5], #8
3:
  ldr x11, [x6]
  sub x11, x11, x2
  cmp x11, x3
  b.hi Loutside
  str x6, [x5]
  ret
.globl NAME(run)
NAME(run):
  stp x29, x30, [sp, #-16]!
  mov x29, sp
  mov x13, x0
  mov x14, x1
  cmp w3, #'v'
  csel x14, x14, x13, eq
  mov w15, w3
  subs x16, x2, #0
  b.le 3f
  mov x17, #0
1:
  tst x17, #1
  csel x0, x13, x14, eq
  cmp w15, #'e'
  b.eq 2f
  bl Lmove_any
  add x17, x17, #1
  cmp x17, x16
  b.ne 1b
  b 3f
2:
  bl Lmove_exact
  add x17, x17, #1
  cmp x17, x16
  b.ne 1b
3:
  ldp x29, x30, [sp], #16
  ret
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
/* rdi is the list. rcx is its length and rsi its values, r8 the first of
   them. */
.Lmove_exact:
  mov 16(%rdi), %rcx
  mov 24(%rdi), %rsi
  test %rcx, %rcx
  je outside
  mov (%rsi), %r8
  dec %rcx
  mov %rcx, %rdx
  sub $8, %rdx
  jb 2f
.p2align 4
1:
  movups 8(%rsi), %xmm0
  movups 24(%rsi), %xmm1
  movups 40(%rsi), %xmm2
  movups 56(%rsi), %xmm3
  movups %xmm0, (%rsi)
  movups %xmm1, 16(%rsi)
  movups %xmm2, 32(%rsi)
  movups %xmm3, 48(%rsi)
  add $64, %rsi
  sub $8, %rdx
  jae 1b
2:
  and $7, %ecx
  je 4f
3:
  mov 8(%rsi), %rax
  mov %rax, (%rsi)
  add $8, %rsi
  dec %ecx
  jne 3b
4:
  mov %r8, (%rsi)
  ret
.p2align 4
/* r9 is the first class that the list accepts and r10 how many follow it. */
.Lmove_any:
  mov 16(%rdi), %rcx
  mov 24(%rdi), %rsi
  mov (%rdi), %r9
  mov 8(%rdi), %r10
  test %rcx, %rcx
  je outside
  mov (%rsi), %r8
  dec %rcx
  je 2f
.p2align 4
1:
  mov 8(%rsi), %rax
  mov (%rax), %rdx
  sub %r9, %rdx
  cmp %r10, %rdx
  ja outside
  mov %rax, (%rsi)
  add $8, %rsi
  dec %rcx
  jne 1b
2:
  mov (%r8), %rdx
  sub %r9, %rdx
  cmp %r10, %rdx
  ja outside
  mov %r8, (%rsi)
  ret
.globl NAME(run)
NAME(run):
  push %rbx
  push %rbp
  push %r12
  push %r13
  push %r14
  mov %rdi, %rbx
  mov %rsi, %rbp
  mov %rdx, %r12
  mov %ecx, %r13d
  cmp $'v', %cl
  cmovne %rdi, %rbp
  xor %r14d, %r14d
  test %r12, %r12
  jle 3f
1:
  mov %rbx, %rdi
  test $1, %r14b
  cmovne %rbp, %rdi
  cmp $'e', %r13b
  je 2f
  call .Lmove_any
  inc %r14
  cmp %r12, %r14
  jne 1b
  jmp 3f
2:
  call .Lmove_exact
  inc %r14
  cmp %r12, %r14
  jne 1b
3:
  pop %r14
  pop %r13
  pop %r12
  pop %rbp
  pop %rbx
  ret
```
