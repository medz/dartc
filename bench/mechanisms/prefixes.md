# Prefixes of strings

[`startsWith`](../../std/lib/core/string.dart#L279-L305) takes a String or
any other `Pattern`, which it asks for
[a match at the start](../../std/lib/core/pattern.dart#L39-L55). The
pattern is known only as a `Pattern`.

Eight texts of 65 characters differ in the first and in the last one. A
prefix of the last text is refused by the others at once (`early`), and one
that begins after the first character only at its end (`full`), so an eighth
of the calls matches. The empty prefix (`empty`) always matches. A class of
the program looks at one character (`custom`) and matches an eighth.

The C tells the two kinds of pattern apart by a tag and calls the matcher of
the program through a pointer. The texts are built before the loop.

## Native measurements

At [afe8340f9](https://github.com/medz/dartc/commit/afe8340f9) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `early 80000000` | 1262 M | 644 M | 1.96 | 348 ms | 147 ms | 2.37 |
| `full 40000000` | 918 M | 452 M | 2.03 | 254 ms | 95.8 ms | 2.65 |
| `empty 80000000` | 1142 M | 807 M | 1.41 | 312 ms | 222 ms | 1.40 |
| `custom 40000000` | 457 M | 126 M | 3.61 | 125 ms | 33.9 ms | 3.70 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 1.6 / 1.5 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 19,068 / 2,948 | 20,400 / 1,308 | 21,680 / 1,155 |
| File | 49,641 / 34,112 | 32,912 / 71,008 | 33,672 / 16,384 |

Each comparison is a call with a test of the width of both texts, and the C knows
that they have one byte per unit. The custom matcher returns an object through
an interface, which the C returns in registers.

## Program and expected output

```dart program.dart
// Arguments: early 80000000
// Arguments: full 40000000
// Arguments: empty 80000000
// Arguments: custom 40000000

final class Unit(final int unit) implements Pattern {
  @override
  Iterable<Match> allMatches(String string, [int start = 0]) =>
      throw UnsupportedError('Only a prefix is asked for');

  @override
  Match? matchAsPrefix(String string, [int start = 0]) =>
      start < string.length && string.codeUnitAt(start) == unit
      ? const Found()
      : null;
}

final class const Found() implements Match {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

int count(List<String> texts, Pattern pattern, int start, int n) {
  var found = 0;
  for (var i = 0; i < n; i++) {
    if (texts[i & 7].startsWith(pattern, start)) found++;
  }
  return found;
}

void main(List<String> args) {
  final n = int.parse(args[1]);
  final texts = [
    for (var i = 0; i < 8; i++) '$i${'abcdefg' * 9}$i',
  ];
  print(switch (args[0]) {
    'early' => count(texts, texts[7].substring(0, 64), 0, n),
    'full' => count(texts, texts[7].substring(1), 1, n),
    'empty' => count(texts, '', 0, n),
    _ => count(texts, Unit(texts[7].codeUnitAt(0)), 0, n),
  });
}
```

```text stdout.early
10000000
```

```text stdout.full
5000000
```

```text stdout.empty
80000000
```

```text stdout.custom
5000000
```

## Common native caller

```c caller.c
#include "caller.h"
typedef struct Text { int64_t length; const char *units; } Text;
extern int64_t count_text(const Text *, Text, int64_t, int64_t);
extern int64_t count_unit(const Text *, char, int64_t, int64_t);
int main(int argc, char **argv) {
  int64_t n = input(argv[2]), found;
  Heap heap = reserve();
  Text texts[8];
  for (int i = 0; i < 8; i++) {
    char *units = take(&heap, 65);
    units[0] = units[64] = '0' + i;
    for (int k = 0; k < 63; k++) units[k + 1] = "abcdefg"[k % 7];
    texts[i] = (Text){65, units};
  }
  switch (argv[1][1]) {
    case 'a': found = count_text(texts, (Text){64, texts[7].units}, 0, n); break;
    case 'm': found = count_text(texts, (Text){0, texts[7].units}, 0, n); break;
    case '\0': return 1;
    default:
      found = argv[1][0] == 'f'
          ? count_text(texts, (Text){64, texts[7].units + 1}, 1, n)
          : count_unit(texts, texts[7].units[0], 0, n);
  }
  printf("%lld\n", (long long)found);
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <string.h>
typedef struct Text { int64_t length; const char *units; } Text;
typedef struct Pattern Pattern;
typedef bool Matcher(const Pattern *, Text, int64_t);
struct Pattern {
  Matcher *matcher; /* None for a text. */
  Text text;
  char unit;
};
static bool match_unit(const Pattern *pattern, Text text, int64_t start) {
  return start < text.length && text.units[start] == pattern->unit;
}
static bool starts(Text text, const Pattern *pattern, int64_t start) {
  if (start < 0 || start > text.length) outside();
  if (pattern->matcher) return pattern->matcher(pattern, text, start);
  Text part = pattern->text;
  return start + part.length <= text.length &&
      memcmp(text.units + start, part.units, part.length) == 0;
}
static __attribute__((noinline)) int64_t count(
    const Text *texts, const Pattern *pattern, int64_t start, int64_t n) {
  int64_t found = 0;
  for (int64_t i = 0; i < n; i++) found += starts(texts[i & 7], pattern, start);
  return found;
}
int64_t count_text(const Text *texts, Text text, int64_t start, int64_t n) {
  Pattern pattern = {NULL, text, 0};
  return count(texts, &pattern, start, n);
}
int64_t count_unit(const Text *texts, char unit, int64_t start, int64_t n) {
  Pattern pattern = {match_unit, {0, NULL}, unit};
  return count(texts, &pattern, start, n);
}
```
