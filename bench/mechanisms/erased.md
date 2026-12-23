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
