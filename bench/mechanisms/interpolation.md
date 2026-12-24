# Short interpolations

[An interpolation gives the text of each expression in
turn](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L9724-L9760). The programs join two numbers and a
name (`numbers`) or two objects whose `toString` joins two numbers
(`objects`), and add up the lengths and the codes of the first digits. [Long
texts](text.md) are written to a `StringBuffer` elsewhere.

The numbers are i & 1023 and i & 7, so the texts repeat after 1,024 calls. The
answer adds the length and the code of the first digit over one cycle in
Python and multiplies the sum by the number of cycles.

A text in the C is its length and its bytes from `malloc`, given back at once.
It writes the digits of a number from the end into a buffer on the stack.

## Native measurements

At [15e37814d](https://github.com/medz/dartc/commit/15e37814d) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `numbers 20480000` | 1086 M | 1811 M | 0.60 | 299 ms | 269 ms | 1.11 |
| `objects 10240000` | 863 M | 2439 M | 0.35 | 233 ms | 357 ms | 0.65 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.2 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 17,824 / 1,568 | 19,168 / 1,836 | 20,832 / 2,081 |
| File | 49,641 / 34,288 | 30,864 / 71,224 | 32,056 / 16,560 |

The hot loop of the C makes the digits by a multiplication, a shift, a
subtraction and a store each, and dartc divides instead. It copies the parts
from the last one to the first, each of up to eight units as one word.

### Assembly

The allocator takes about three quarters of the time of the C on macOS, `memcpy`
11 to 13% and its own code 6% of `numbers` and 10% of `objects`. The digits are
what an author would write for a number of any size:

```text
umulh x13, x9, x11           ; a tenth, times eight
lsr   x13, x13, #3
msub  w14, w13, w12, w9
orr   w14, w14, #0x30
strb  w14, [x10, w15, sxtw]
```

Three assembly controls counted the digits first and wrote them right into the
text: with this loop, and without a branch from the end and from the start of
the text. They took 0.84 to 1.02 times the cycles of the C on macOS, but 0.95 to
1.6 times its time on Linux. So the C stays the control.

## Program and expected output

```dart program.dart
// Arguments: numbers 20480000
// Arguments: objects 10240000

final class Point(final int x, final int y) {
  @override
  String toString() => '($x, $y)';
}

String numbers(int i, String name) => '${i & 1023} $name ${i & 7}';

String objects(Object a, Object b) => '$a-$b';

void main(List<String> args) {
  final n = int.parse(args[1]);
  final name = 'item${args.length}';
  final other = Point(args.length, 1);
  var total = 0;
  for (var i = 0; i < n; i++) {
    if (args[0] == 'numbers') {
      final text = numbers(i, name);
      total += text.length + text.codeUnitAt(0);
    } else {
      final text = objects(Point(i & 1023, i & 7), other);
      total += text.length + text.codeUnitAt(1);
    }
  }
  print(total);
}
```

```text stdout.numbers
1306980000
```

```text stdout.objects
694450000
```

## Common native caller

```c caller.c
#include "caller.h"
typedef struct Text { int64_t length; char units[]; } Text;
extern int64_t run_numbers(int64_t, const Text *), run_objects(int64_t, int64_t);
int main(int argc, char **argv) {
  Heap heap = reserve();
  int64_t n = input(argv[2]);
  Text *name = take(&heap, sizeof(Text) + 32);
  name->length = snprintf(name->units, 32, "item%d", argc - 1);
  printf("%lld\n", (long long)(argv[1][0] == 'n' ? run_numbers(n, name)
                                                 : run_objects(n, argc - 1)));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <stdlib.h>
#include <string.h>
typedef struct Text { int64_t length; char units[]; } Text;
static Text *text(int64_t length) {
  Text *text = malloc(sizeof(Text) + length);
  if (!text) exhausted();
  text->length = length;
  return text;
}
/* Digits from the end of a buffer. */
typedef struct Digits { int length; char units[20]; } Digits;
static void write(Digits *digits, int64_t value) {
  uint64_t rest = value < 0 ? -(uint64_t)value : (uint64_t)value;
  int at = 20;
  do {
    digits->units[--at] = '0' + rest % 10;
    rest /= 10;
  } while (rest);
  if (value < 0) digits->units[--at] = '-';
  digits->length = 20 - at;
}
static char *append(char *to, const char *units, int64_t length) {
  memcpy(to, units, length);
  return to + length;
}
static char *digits(char *to, const Digits *digits) {
  return append(to, digits->units + 20 - digits->length, digits->length);
}
static __attribute__((noinline)) Text *numbers(int64_t i, const Text *name) {
  Digits a, b;
  write(&a, i & 1023);
  write(&b, i & 7);
  Text *result = text(a.length + b.length + name->length + 2);
  char *to = digits(result->units, &a);
  *to++ = ' ';
  to = append(to, name->units, name->length);
  *to++ = ' ';
  digits(to, &b);
  return result;
}
typedef struct Point { Text *(*text)(const struct Point *); int64_t x, y; } Point;
static Text *point_text(const Point *point) {
  Digits x, y;
  write(&x, point->x);
  write(&y, point->y);
  Text *result = text(x.length + y.length + 4);
  char *to = result->units;
  *to++ = '(';
  to = digits(to, &x);
  *to++ = ',';
  *to++ = ' ';
  *digits(to, &y) = ')';
  return result;
}
static __attribute__((noinline)) Text *objects(const Point *a, const Point *b) {
  Text *left = a->text(a), *right = b->text(b);
  Text *result = text(left->length + right->length + 1);
  char *to = append(result->units, left->units, left->length);
  *to++ = '-';
  append(to, right->units, right->length);
  free(left);
  free(right);
  return result;
}
static int64_t measure(Text *text, int64_t at) {
  if (at >= text->length) outside();
  int64_t value = text->length + text->units[at];
  free(text);
  return value;
}
int64_t run_numbers(int64_t n, const Text *name) {
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++) total += measure(numbers(i, name), 0);
  return total;
}
int64_t run_objects(int64_t n, int64_t x) {
  Point other = {point_text, x, 1};
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++) {
    Point point = {point_text, i & 1023, i & 7};
    total += measure(objects(&point, &other), 1);
  }
  return total;
}
```
