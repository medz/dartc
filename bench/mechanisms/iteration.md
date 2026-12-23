# Loops over iterables

One function adds up what [an iterator](../../std/lib/core/iterator.dart#L35-L60)
gives, for a growable list (`list`) and for a class of the program (`custom`),
and stops at a limit (`early`). [A loop asks for one value after the
other](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L18547-L18565).

The numbers are 0 to 999, and 0 to 2 up to the limit of `early`, which add up
to 499,500 and 3 in each round.

The C calls the iterator of the program through pointers and keeps it on the
stack. The one of a list looks at the length in each step, since a change of
it is an error.

## Native measurements

At [afe8340f9](https://github.com/medz/dartc/commit/afe8340f9) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `list 200000` | 822 M | 625 M | 1.32 | 233 ms | 225 ms | 1.04 |
| `custom 100000` | 736 M | 710 M | 1.04 | 204 ms | 195 ms | 1.04 |
| `early 20000000` | 329 M | 566 M | 0.58 | 91.7 ms | 156 ms | 0.59 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.2 / 1.5 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 18,544 / 844 | 19,872 / 1,132 | 21,088 / 1,002 |
| File | 49,641 / 34,016 | 32,144 / 71,128 | 32,952 / 16,432 |

Both follow an iterator, and dartc has its calls inlined in the loop. On Linux the
three are at the level of the C. The cause of the 1.3 of `list` on macOS is open.

## Program and expected output

```dart program.dart
// Arguments: list 200000
// Arguments: custom 100000
// Arguments: early 20000000

final class Numbers(final int count) extends Iterable<int> {
  @override
  Iterator<int> get iterator => Counter(count);
}

final class Counter(final int count) implements Iterator<int> {
  int _next = 0;

  @override
  int get current => _next - 1;

  @override
  bool moveNext() => _next < count && ++_next > 0;
}

int sum(Iterable<int> values, int limit) {
  var sum = 0;
  for (final value in values) {
    if (value == limit) break;
    sum += value;
  }
  return sum;
}

void main(List<String> args) {
  final rounds = int.parse(args[1]);
  final Iterable<int> values = args[0] == 'list'
      ? [for (var i = 0; i < 1000; i++) i]
      : Numbers(1000);
  final limit = args[0] == 'early' ? 3 : 1000;
  var total = 0;
  for (var round = 0; round < rounds; round++) {
    total += sum(values, limit);
  }
  print(total);
}
```

```text stdout.list
99900000000
```

```text stdout.custom
49950000000
```

```text stdout.early
60000000
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t run_list(const int64_t *, int64_t, int64_t, int64_t);
extern int64_t run_custom(int64_t, int64_t, int64_t);
int main(int argc, char **argv) {
  int64_t rounds = input(argv[2]), total;
  if (argv[1][0] == 'l') {
    Heap heap = reserve();
    int64_t *values = take(&heap, 1000 * sizeof(int64_t));
    for (int64_t i = 0; i < 1000; i++) values[i] = i;
    total = run_list(values, 1000, 1000, rounds);
  } else {
    total = run_custom(1000, argv[1][0] == 'e' ? 3 : 1000, rounds);
  }
  printf("%lld\n", (long long)total);
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
typedef struct Iterator {
  bool (*next)(struct Iterator *);
  int64_t position, count, current;
  const struct Iterable *source;
} Iterator;
typedef struct Iterable {
  Iterator (*iterator)(const struct Iterable *);
  int64_t length;
  const int64_t *values;
} Iterable;
static bool next_element(Iterator *it) {
  if (it->source->length != it->count) outside();
  if (it->position == it->count) return false;
  it->current = it->source->values[it->position++];
  return true;
}
static Iterator elements(const Iterable *list) {
  return (Iterator){next_element, 0, list->length, 0, list};
}
static bool next_number(Iterator *it) {
  if (it->position == it->count) return false;
  it->current = it->position++;
  return true;
}
static Iterator numbers(const Iterable *numbers) {
  return (Iterator){next_number, 0, numbers->length, 0, numbers};
}
static int64_t sum(const Iterable *values, int64_t limit) {
  int64_t sum = 0;
  Iterator it = values->iterator(values);
  while (it.next(&it)) {
    if (it.current == limit) break;
    sum += it.current;
  }
  return sum;
}
static __attribute__((noinline)) int64_t run(
    const Iterable *values, int64_t limit, int64_t rounds) {
  int64_t total = 0;
  for (int64_t round = 0; round < rounds; round++) total += sum(values, limit);
  return total;
}
int64_t run_list(const int64_t *values, int64_t length, int64_t limit,
                 int64_t rounds) {
  Iterable list = {elements, length, values};
  return run(&list, limit, rounds);
}
int64_t run_custom(int64_t count, int64_t limit, int64_t rounds) {
  Iterable custom = {numbers, count, NULL};
  return run(&custom, limit, rounds);
}
```
