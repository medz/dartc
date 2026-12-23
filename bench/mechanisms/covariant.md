# Writing to a covariant list

Two lists of different element types are used as `List<Animal>` and exchange
their elements. The value of `[]=` is [covariant by
class](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L2602-L2614), so [each write checks it against the element type
of the list](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13360-L13363). The dogs have two classes, and a
comparison with a single one is not enough.

The weights are i in one list and 1 in the other. An odd number of rounds
exchanges them. The sums of i times the weight are then n(n - 1)/2 and
(n - 1)n(2n - 1)/6. At last a cat takes the final place of the second list.
The next exchange fails there with a `TypeError`, after the other pairs have
changed places.

A class and its subclasses have consecutive numbers. A list has the first
number it accepts and how many follow, so one subtraction and one unsigned
comparison test a write. The test of each write and the index check of the
second list remain in the C. The loop changes only elements, so the C and the
assembly read the length, storage and class numbers of both lists before it.

## Native measurements

At [31c99ba68](https://github.com/medz/dartc/commit/31c99ba68) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `1000 60001` | 130 M | 129 M | 1.00 | 35.2 ms | 36.0 ms | 0.98 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 1.6 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 24,252 / 1,432 | 25,600 / 1,364 | 26,912 / 1,287 |
| File | 66,057 / 33,872 | 42,384 / 70,856 | 42,800 / 16,264 |

dartc too reads the lengths, storages and class numbers of both lists once and asks
once before the loop whether the collector has to know of what they get.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `1000 60001` | 129 M | 130 M | 1.01 | 36.0 ms | 35.3 ms | 0.98 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 1,432 / 1,416 | 1,364 / 1,348 | 1,287 / 1,263 |
| File | 33,872 / 33,872 | 70,856 / 70,952 | 16,264 / 16,232 |

## Program and expected output

```dart program.dart
// Arguments: 1000 60001

sealed class Animal(final int weight);

final class Cat(super.weight) extends Animal;

base class Dog(super.weight) extends Animal;

final class Puppy(super.weight) extends Dog;

void exchange(List<Animal> left, List<Animal> right) {
  for (var i = 0; i < left.length; i++) {
    final animal = left[i];
    left[i] = right[i];
    right[i] = animal;
  }
}

int total(List<Animal> animals) {
  var total = 0;
  for (var i = 0; i < animals.length; i++) {
    total += i * animals[i].weight;
  }
  return total;
}

void main(List<String> args) {
  final n = int.parse(args[0]);
  final rounds = int.parse(args[1]);
  final dogs = [for (var i = 0; i < n; i++) i.isEven ? Dog(i) : Puppy(i)];
  final animals = <Animal>[for (var i = 0; i < n; i++) Dog(1)];
  for (var round = 0; round < rounds; round++) {
    exchange(dogs, animals);
  }
  print('${total(dogs)} ${total(animals)}');
  animals[n - 1] = Cat(1);
  try {
    exchange(dogs, animals);
  } on TypeError {
    print('${total(dogs)} ${total(animals)}');
  }
}
```

```text stdout
499500 332833500
331836498 499500
```

## Common native caller

```c caller.c
#include "caller.h"
/* A class and those below it have consecutive numbers. */
enum { ANIMAL, CAT, DOG, PUPPY };
typedef struct Animal { int64_t class, weight; } Animal;
typedef struct List {
  Animal **elements;
  int64_t length;
  uint64_t first, below;
} List;
extern bool exchange(List *, List *);
static Animal *create(Heap *heap, int64_t class, int64_t weight) {
  Animal *animal = take(heap, sizeof(Animal));
  *animal = (Animal){class, weight};
  return animal;
}
static long long total(List *list) {
  int64_t total = 0;
  for (int64_t i = 0; i < list->length; i++)
    total += i * list->elements[i]->weight;
  return total;
}
int main(int argc, char **argv) {
  int64_t n = input(argv[1]), rounds = input(argv[2]);
  Heap heap = reserve();
  List dogs = {take(&heap, n * sizeof(Animal *)), n, DOG, PUPPY - DOG};
  List animals = {take(&heap, n * sizeof(Animal *)), n, ANIMAL, PUPPY - ANIMAL};
  for (int64_t i = 0; i < n; i++) {
    dogs.elements[i] = create(&heap, i & 1 ? PUPPY : DOG, i);
    animals.elements[i] = create(&heap, DOG, 1);
  }
  for (int64_t round = 0; round < rounds; round++)
    if (!exchange(&dogs, &animals)) return 1;
  printf("%lld %lld\n", total(&dogs), total(&animals));
  animals.elements[n - 1] = create(&heap, CAT, 1);
  if (!exchange(&dogs, &animals))
    printf("%lld %lld\n", total(&dogs), total(&animals));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
typedef struct Animal { int64_t class, weight; } Animal;
typedef struct List {
  Animal **elements;
  int64_t length;
  uint64_t first, below;
} List;
static bool store(List *list, int64_t i, Animal *animal) {
  if (animal->class - list->first > list->below) return false;
  list->elements[i] = animal;
  return true;
}
bool exchange(List *a, List *b) {
  List left = *a, right = *b;
  for (int64_t i = 0; i < left.length; i++) {
    if (i >= right.length) outside();
    Animal *animal = left.elements[i];
    if (!store(&left, i, right.elements[i])) return false;
    if (!store(&right, i, animal)) return false;
  }
  return true;
}
```

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
/* A list holds its elements at 0, its length at 8, and the first class it
   accepts at 16 with the number of classes below that at 24. */
.globl NAME(exchange)
NAME(exchange):
  ldp x2, x3, [x0]
  ldp x4, x5, [x0, #16]
  ldp x6, x7, [x1]
  ldp x8, x9, [x1, #16]
  mov x10, #0
  cmp x3, #0
  b.le Ldone
Lnext:
  cmp x10, x7
  b.ge Loutside
  ldr x11, [x2, x10, lsl #3]
  ldr x12, [x6, x10, lsl #3]
  ldr x13, [x12]
  sub x13, x13, x4
  cmp x13, x5
  b.hi Lrefused
  str x12, [x2, x10, lsl #3]
  ldr x13, [x11]
  sub x13, x13, x8
  cmp x13, x9
  b.hi Lrefused
  str x11, [x6, x10, lsl #3]
  add x10, x10, #1
  cmp x10, x3
  b.lt Lnext
Ldone:
  mov w0, #1
  ret
Lrefused:
  mov w0, #0
  ret
Loutside:
  b NAME(outside)
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
/* A list holds its elements at 0, its length at 8, and the first class it
   accepts at 16 with the number of classes below that at 24. */
.globl NAME(exchange)
NAME(exchange):
  push %rbx
  push %rbp
  mov (%rdi), %r8
  mov 8(%rdi), %r9
  mov 16(%rdi), %r10
  mov 24(%rdi), %r11
  mov (%rsi), %rbx
  mov 8(%rsi), %rbp
  mov 16(%rsi), %rdi
  mov 24(%rsi), %rsi
  xor %eax, %eax
  test %r9, %r9
  jle .Ldone
.Lnext:
  cmp %rbp, %rax
  jge .Loutside
  mov (%rbx,%rax,8), %rdx
  mov (%rdx), %rcx
  sub %r10, %rcx
  cmp %r11, %rcx
  ja .Lrefused
  mov (%r8,%rax,8), %rcx
  mov %rdx, (%r8,%rax,8)
  mov (%rcx), %rdx
  sub %rdi, %rdx
  cmp %rsi, %rdx
  ja .Lrefused
  mov %rcx, (%rbx,%rax,8)
  inc %rax
  cmp %r9, %rax
  jl .Lnext
.Ldone:
  mov $1, %eax
.Lreturn:
  pop %rbp
  pop %rbx
  ret
.Lrefused:
  xor %eax, %eax
  jmp .Lreturn
.Loutside:
  and $-16, %rsp
  call NAME(outside)
```
