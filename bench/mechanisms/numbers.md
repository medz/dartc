# Numbers of either type

Two lists of `num` hold the numbers 0 to 999, some as `int` and some as
`double`. [Numbers are equal by their value](../../std/lib/core/num.dart#L18-L47),
and [equal ones have equal hashes](../../std/lib/core/num.dart#L49-L56).
The second list has half more for each odd multiple of five, which leaves 900
equal pairs in each round (`equal`). A map with the numbers of the first list
as its keys has as many of the second (`keys`).

A number in the C is a word and the type of it. An `int` equals a `double` if
the conversion of either gives the other. The hash of a whole `double` is that
of the `int`. The map is [the common table](table.h).

## Native measurements

At [afe8340f9](https://github.com/medz/dartc/commit/afe8340f9) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `equal 100000` | 577 M | 403 M | 1.43 | 160 ms | 182 ms | 0.88 |
| `keys 50000` | 834 M | 455 M | 1.83 | 229 ms | 172 ms | 1.33 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 1.7 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 24,224 / 2,408 | 25,552 / 2,968 | 27,808 / 3,006 |
| File | 66,057 / 34,144 | 40,080 / 71,008 | 41,672 / 16,384 |

An element of the list is a reference, a small integer or a boxed double, and
each comparison tells them apart. The C reads a tag beside the number. A
barrier in the C keeps every round of `equal`.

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
static __attribute__((noinline)) int64_t equal(
    const Number *a, const Number *b, int64_t n) {
  /* Without this, the rounds after the first are the result of the first. */
  __asm__ volatile("" ::: "memory");
  int64_t count = 0;
  for (int64_t i = 0; i < n; i++) count += same(&a[i], &b[i]);
  return count;
}
static __attribute__((noinline)) int64_t found(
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
