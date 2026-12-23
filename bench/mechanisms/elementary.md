# Elementary functions

The ten functions of [dart:math](../../std/lib/math/math.dart#L136-L255)
are called through a pointer with 65,536 arguments each, spread evenly over a
range. Equal steps through it would be a pattern that branch predictors learn,
so shifts and products mix the order. Each round starts at another argument. The output is the sum of a round times a thousand as an integer.

Python computed the sums with `math.fsum` and
the C library of macOS. No sum is near a half, and an error below one unit in
the last place of each term changes none.

The C calls the library of the host, which is part of what is compared.

## Native measurements

At [afe8340f9](https://github.com/medz/dartc/commit/afe8340f9) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `sin 200` | 160 M | 371 M | 0.43 | 42.9 ms | 163 ms | 0.26 |
| `cos 200` | 161 M | 343 M | 0.47 | 43.3 ms | 181 ms | 0.24 |
| `tan 200` | 207 M | 347 M | 0.59 | 56.0 ms | 128 ms | 0.44 |
| `asin 200` | 205 M | 312 M | 0.66 | 55.2 ms | 159 ms | 0.35 |
| `acos 200` | 205 M | 451 M | 0.46 | 54.7 ms | 158 ms | 0.35 |
| `atan 200` | 192 M | 396 M | 0.49 | 51.5 ms | 60.4 ms | 0.85 |
| `atan2 200` | 337 M | 964 M | 0.35 | 92.2 ms | 217 ms | 0.43 |
| `exp 200` | 107 M | 318 M | 0.34 | 28.7 ms | 24.5 ms | 1.17 |
| `log 200` | 134 M | 129 M | 1.04 | 35.9 ms | 31.6 ms | 1.13 |
| `pow 200` | 346 M | 543 M | 0.64 | 93.9 ms | 78.3 ms | 1.20 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 1.6 / 1.5 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 26,340 / 1,148 | 27,664 / 1,536 | 41,184 / 1,530 |
| File | 66,057 / 34,032 | 49,552 / 71,024 | 63,368 / 16,504 |

dartc carries its own functions, and the C calls those of the system. On Linux
`exp`, `log` and `pow` of glibc take 11 to 17% less time.

### Assembly

The functions of the library take 90 to 97% of the time of the C on macOS, and
71% for `log`, the shortest. The loop is what an author would write, and so
there is no assembly control:

```text
and   x9, x8, #0xffff        ; i + round
ubfx  x8, x8, #7, #9
eor   w8, w8, w9
mul   w8, w8, w22
ubfx  w9, w8, #9, #7
eor   w8, w9, w8
mul   w8, w8, w23
and   x8, x8, #0xffff
eor   x8, x8, x8, lsr #6     ; the mixed place
ucvtf d0, x8
fmadd d0, d10, d0, d8        ; low + step * at
blr   x19
fadd  d9, d9, d0
```

## Program and expected output

```dart program.dart
// Arguments: sin 200
// Arguments: cos 200
// Arguments: tan 200
// Arguments: asin 200
// Arguments: acos 200
// Arguments: atan 200
// Arguments: atan2 200
// Arguments: exp 200
// Arguments: log 200
// Arguments: pow 200

import 'dart:math';

/// Takes the numbers below 65536 to each other in no order.
int mixed(int i) {
  final first = (i ^ i >>> 7) * 40503 & 65535;
  final second = (first ^ first >>> 9) * 27205 & 65535;
  return second ^ second >>> 6;
}

double one(int rounds, double low, double high, double Function(double) f) {
  final step = (high - low) / 65536;
  var sum = 0.0;
  for (var round = 0; round < rounds; round++) {
    sum = 0;
    for (var i = 0; i < 65536; i++) {
      final at = mixed((i + round) & 65535);
      sum += f(low + step * at);
    }
  }
  return sum;
}

/// The first argument goes up from [low] by [step].
double two(
  int rounds,
  double low,
  double step,
  double Function(double, double) f,
) {
  var sum = 0.0;
  for (var round = 0; round < rounds; round++) {
    sum = 0;
    for (var i = 0; i < 65536; i++) {
      final at = mixed((i + round) & 65535);
      sum += f(low + step * at, -3 + 6 / 65536 * ((at * 7919) & 65535));
    }
  }
  return sum;
}

void main(List<String> args) {
  final rounds = int.parse(args[1]);
  final sum = switch (args[0]) {
    'sin' => one(rounds, -10, 10, sin),
    'cos' => one(rounds, -10, 10, cos),
    'tan' => one(rounds, -1.5, 1.5, tan),
    'asin' => one(rounds, -1, 1, asin),
    'acos' => one(rounds, -1, 1, acos),
    'atan' => one(rounds, -8, 8, atan),
    'exp' => one(rounds, -5, 5, exp),
    'log' => one(rounds, 0.5, 1000, log),
    'atan2' => two(rounds, -8, 1 / 4096, atan2),
    _ => two(rounds, 0.5, 1 / 16384, (x, y) => pow(x, y).toDouble()),
  };
  print((sum * 1000).round());
}
```

```text stdout.sin
544
```

```text stdout.cos
-3565297
```

```text stdout.tan
-14101
```

```text stdout.asin
-1571
```

```text stdout.acos
102945279
```

```text stdout.atan
-1446
```

```text stdout.atan2
420
```

```text stdout.exp
972522120
```

```text stdout.log
387416038
```

```text stdout.pow
246100801
```

## Common native caller

```c caller.c
// Links on linux: -lm
#include "caller.h"
#include <math.h>
extern double one(int64_t, double, double, double (*)(double));
extern double two(int64_t, double, double, double (*)(double, double));
int main(int argc, char **argv) {
  static const struct { const char *name; double (*f)(double), low, high; } ones[] = {
    {"sin", sin, -10, 10}, {"cos", cos, -10, 10}, {"tan", tan, -1.5, 1.5},
    {"asin", asin, -1, 1}, {"acos", acos, -1, 1}, {"atan", atan, -8, 8},
    {"exp", exp, -5, 5}, {"log", log, 0.5, 1000}};
  int64_t rounds = input(argv[2]);
  double sum = 0;
  for (int i = 0; i < 8; i++) {
    if (strcmp(argv[1], ones[i].name) == 0)
      sum = one(rounds, ones[i].low, ones[i].high, ones[i].f);
  }
  if (strcmp(argv[1], "atan2") == 0) sum = two(rounds, -8, 1.0 / 4096, atan2);
  if (strcmp(argv[1], "pow") == 0) sum = two(rounds, 0.5, 1.0 / 16384, pow);
  printf("%lld\n", llround(sum * 1000));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
static inline int64_t mixed(int64_t i) {
  int64_t first = ((i ^ i >> 7) * 40503) & 65535;
  int64_t second = ((first ^ first >> 9) * 27205) & 65535;
  return second ^ second >> 6;
}
double one(int64_t rounds, double low, double high, double (*f)(double)) {
  double step = (high - low) / 65536, sum = 0;
  for (int64_t round = 0; round < rounds; round++) {
    sum = 0;
    for (int64_t i = 0; i < 65536; i++) {
      int64_t at = mixed((i + round) & 65535);
      sum += f(low + step * at);
    }
  }
  return sum;
}
double two(int64_t rounds, double low, double step,
           double (*f)(double, double)) {
  double sum = 0;
  for (int64_t round = 0; round < rounds; round++) {
    sum = 0;
    for (int64_t i = 0; i < 65536; i++) {
      int64_t at = mixed((i + round) & 65535);
      sum += f(low + step * at, -3 + 6.0 / 65536 * ((at * 7919) & 65535));
    }
  }
  return sum;
}
```
