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

At [afe8340f9](https://github.com/medz/dartc/commit/afe8340f9) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `exact 100000` | 120 M | 38.9 M | 3.10 | 32.7 ms | 29.0 ms | 1.13 |
| `widened 100000` | 160 M | 158 M | 1.01 | 56.3 ms | 42.4 ms | 1.33 |
| `varying 100000` | 160 M | 158 M | 1.02 | 56.2 ms | 42.4 ms | 1.32 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 1.6 / 1.5 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 24,632 / 1,100 | 25,968 / 1,192 | 27,296 / 1,145 |
| File | 66,057 / 33,872 | 42,640 / 70,920 | 43,232 / 16,296 |

The C moves the references of `exact` with vectors. dartc also asks for each
stored object whether the collector has to know. The checked loops call the
same test for each element as the C.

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
