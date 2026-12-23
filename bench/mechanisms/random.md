# Seeded random numbers

[A seed gives the same numbers each
time](../../src/sdk/std/lib/math/random.dart#L7-L31), and which ones they are
is free. The programs draw numbers below 1,000 from one generator (`draw`) or
the first number of as many (`create`), and tell whether each was in range and
their mean within one of 499.5. Its standard error is 0.09 for ten million
draws.

Both use SplitMix64. A number is the upper half of the product of the bound
and 32 random bits. One more draw replaces those that would favor a number.

## Program and expected output

```dart program.dart
// Arguments: draw 200000000
// Arguments: create 200000000

import 'dart:math';

void main(List<String> args) {
  final n = int.parse(args[1]);
  final bound = args.length * 500;
  var sum = 0, least = bound, greatest = 0;
  final one = Random(n), shared = args[0] == 'draw';
  for (var i = 0; i < n; i++) {
    final value = (shared ? one : Random(i)).nextInt(bound);
    sum += value;
    if (value < least) least = value;
    if (value > greatest) greatest = value;
  }
  print('$least $greatest ${(2 * sum - 999 * n).abs() < 2 * n}');
}
```

```text stdout
0 999 true
```

## Common native caller

```c caller.c
#include "caller.h"
extern void run(int64_t, uint64_t, bool, int64_t *);
int main(int argc, char **argv) {
  int64_t n = input(argv[2]), found[3];
  run(n, (argc - 1) * 500, argv[1][0] == 'd', found);
  int64_t off = 2 * found[2] - 999 * n;
  bool centered = (off < 0 ? -off : off) < 2 * n;
  printf("%lld %lld %s\n", (long long)found[0], (long long)found[1],
         centered ? "true" : "false");
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
typedef struct Random { uint64_t state; } Random;
static uint64_t next_word(Random *random) {
  uint64_t word = random->state += 0x9e3779b97f4a7c15;
  word = (word ^ word >> 30) * 0xbf58476d1ce4e5b9;
  word = (word ^ word >> 27) * 0x94d049bb133111eb;
  return word ^ word >> 31;
}
static int64_t next_int(Random *random, uint64_t max) {
  if (max - 1 >= (uint64_t)1 << 32) outside();
  uint64_t product = (next_word(random) >> 32) * max;
  if ((uint32_t)product < max) {
    uint64_t excess = ((uint64_t)1 << 32) % max;
    while ((uint32_t)product < excess)
      product = (next_word(random) >> 32) * max;
  }
  return product >> 32;
}
void run(int64_t n, uint64_t bound, bool shared, int64_t *found) {
  Random one = {n};
  int64_t sum = 0, least = bound, greatest = 0;
  for (int64_t i = 0; i < n; i++) {
    Random own = {i};
    int64_t value = next_int(shared ? &one : &own, bound);
    sum += value;
    if (value < least) least = value;
    if (value > greatest) greatest = value;
  }
  found[0] = least;
  found[1] = greatest;
  found[2] = sum;
}
```
