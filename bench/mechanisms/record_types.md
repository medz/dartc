# The type of a triangle

A point holds a reference and two coordinates. The coordinates change every
iteration. The [type of a record](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/records/feature-specification.md#L723-L771)
depends on the types of its fields. Each reference here can only be a
`Vertex`, so every triangle has the same type. After folding the comparison
the sum still depends on the argument. Each block of 256 adds 32,640.

dartc used to build the type of each point and then the type of the
triangle. A closed field type now contributes to a single constant, even
inside another record. Where a field can have several types, dartc can
select from a small set of constants. A box can use its tag alone only
when all the records stored in it agree. Other boxes still need field
tests. This distinction matters for `List<Object>`.

## Program and expected output

```dart program.dart
// Arguments: 32000000
final class Vertex(final int id) {}

typedef Point = ({Vertex source, int x, int y});
typedef Triangle = ({Point a, Point b, Point c});

void main(List<String> args) {
  final a = Vertex(1), b = Vertex(2), c = Vertex(3);
  final n = int.parse(args.single);
  var total = 0;
  for (var i = 0; i < n; i++) {
    final t = (
      a: (source: a, x: i, y: i + 1),
      b: (source: b, x: i + 1, y: i + 3),
      c: (source: c, x: i + 3, y: i + 2),
    );
    if (t.runtimeType == Triangle) total += t.a.x & 255;
  }
  print(total);
}
```

```text stdout
4080000000
```

## Small classes

The same input and answer apply to the class control.

```dart classes.dart
// Arguments: 32000000
final class Vertex(final int id) {}

final class Point(final Vertex source, final int x, final int y) {}

final class Triangle(final Point a, final Point b, final Point c) {}

void main(List<String> args) {
  final a = Vertex(1), b = Vertex(2), c = Vertex(3);
  final n = int.parse(args.single);
  var total = 0;
  for (var i = 0; i < n; i++) {
    final t = Triangle(
      Point(a, i, i + 1),
      Point(b, i + 1, i + 3),
      Point(c, i + 3, i + 2),
    );
    if (t.runtimeType == Triangle) total += t.a.x & 255;
  }
  print(total);
}
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t run(int64_t n);
int main(int argc, char **argv) {
  if (argc != 2) return 1;
  printf("%lld\n", (long long)run(input(argv[1])));
  return 0;
}
```

## C

The compiler can resolve the type test in C as well.

```c kernel.c
#include "control.h"
typedef struct { int64_t id; } Vertex;
typedef struct { const Vertex *source; int64_t x, y; } Point;
typedef struct { Point a, b, c; } Triangle;

int64_t run(int64_t n) {
  Vertex a = {1}, b = {2}, c = {3};
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++) {
    Triangle t = {{&a, i, i + 1}, {&b, i + 1, i + 3}, {&c, i + 3, i + 2}};
    if (_Generic(t, Triangle: 1, default: 0)) total += t.a.x & 255;
  }
  return total;
}
```

## Scalar loops

The assembly controls keep one addition per triangle.

```asm arm64.S
#include "control.h"
.p2align 2
.globl NAME(run)
NAME(run):
  mov x1, #0
  mov x2, #0
  cmp x0, #0
  b.le 2f
1:
  and x3, x1, #255
  add x1, x1, #1
  add x2, x2, x3
  cmp x1, x0
  b.lt 1b
2:
  mov x0, x2
  ret
```

```asm x64.S
#include "control.h"
.p2align 4
.globl NAME(run)
NAME(run):
  xor %eax, %eax
  xor %ecx, %ecx
  test %rdi, %rdi
  jle 2f
1:
  movzbl %cl, %edx
  inc %rcx
  add %rdx, %rax
  cmp %rdi, %rcx
  jl 1b
2:
  ret
```

## Measurements

The baseline is `9775ffbfe`. Each cell below gives the bytes of the linked
file and its text section. The first three rows use the program above.
On macOS both versions still occupy the same number of pages. Its file
size includes the signature and depends on the length of the source name.

| Program and target | Before | After | Small classes |
| --- | ---: | ---: | ---: |
| Triangle, Linux x64 | 29,488 / 21,472 | 24,080 / 18,672 | 24,144 / 18,672 |
| Triangle, Linux ARM64 | 29,328 / 20,672 | 23,696 / 17,952 | 23,696 / 17,952 |
| Triangle, macOS ARM64 | 49,625 / 19,712 | 49,625 / 16,984 | 49,625 / 16,984 |
| Type text, Linux x64 | 14,816 / 10,864 | 1,256 / 640 | 1,256 / 640 |
| Type text, Linux ARM64 | 14,224 / 9,904 | 1,336 / 720 | 1,336 / 720 |
| Type text, macOS ARM64 | 33,193 / 8,916 | 16,617 / 360 | 16,623 / 360 |
| Two fields, Linux x64 | 13,264 / 9,984 | 1,256 / 640 | 1,256 / 640 |
| Two fields, Linux ARM64 | 12,688 / 9,104 | 1,336 / 720 | 1,336 / 720 |
| Two fields, macOS ARM64 | 33,191 / 8,112 | 16,615 / 360 | 16,621 / 360 |

For the type text rows save the two programs as `inspect.dart` and
`inspect_class.dart`. Use `void main()`, remove the declaration of `n`
and write `i < 8000000` in the loop condition. Replace the comparison
and addition with `total += t.runtimeType.toString().length;`.
The record type has 107 characters and the class name has eight. Check
856,000,000 and 64,000,000 respectively. The fixed count removes the
argument parser. Once dartc knows the type, the length is a constant.
This accounts for the much larger reduction in these rows.

The two-field case uses the same operation on one reference and an
integer. For `named_class.dart`, replace the record with `Entry(Cell(i), i)`.
The lengths are 21 and 5, giving 84,000,000 and 20,000,000 respectively.

```dart named.dart
final class Cell(final int id) {}
final class Entry(final Cell cell, final int id) {}

void main() {
  var total = 0;
  for (var i = 0; i < 4000000; i++) {
    final entry = (cell: Cell(i), id: i);
    total += entry.runtimeType.toString().length;
  }
  print(total);
}
```

### Boxing and type tests

This smaller program also compares two types, this time after storing the
record as an `Object`. The sum for 4,000,000 iterations is 510,000,000.

```dart boxed.dart
// Arguments: 4000000
final class Cell(final int id) {}
Type typeOf<T>() => T;
final class Small(final int x, final Cell c, final bool b) {}

void main(List<String> args) {
  final n = int.parse(args[0]), cell = Cell(n);
  final wanted = typeOf<(int, Cell, bool)>();
  var sum = 0;
  final values = <Object>[];
  for (var i = 0; i < 256; i++) {
    values.add((i, cell, i.isOdd));
  }
  for (var i = 0; i < n; i++) {
    final v = values[i & 255];
    if (v.runtimeType == wanted) sum += i & 255;
  }
  print(sum);
}
```

For the local version omit the list and use `final v = (i, cell, i.isOdd);`.
For the class controls use `Small(i, cell, i.isOdd)` and `typeOf<Small>()`.
To time `is` on the list, test `v is (int, Cell, bool)` or `v is Small`.
For `as`, replace the conditional addition with
`sum += (v as (int, Cell, bool)).$1;` or `sum += (v as Small).x;`.

| Linux x64, file / text bytes | Before | After | Small class |
| --- | ---: | ---: | ---: |
| Local | 28,184 / 20,864 | 23,952 / 18,608 | 23,952 / 18,608 |
| Boxed | 30,912 / 22,112 | 29,856 / 21,248 | 29,368 / 20,992 |
| Boxed `is` | 24,928 / 19,456 | 24,816 / 19,344 | 24,448 / 19,104 |
| Boxed `as` | 24,928 / 19,456 | 24,864 / 19,392 | 24,528 / 19,120 |

### Elapsed time

The host was an Apple M3 Max running macOS 27.3. These are milliseconds
from process launch through exit. Each entry gives the median and the
spread of 11 runs after one warmup, dropping the two extremes for the
spread. The order rotates and reverses on alternate rounds. A second run
of the baseline in each round gives the control. Every run checks stdout.

| macOS ARM64 | Before | After | Control | Small classes |
| --- | ---: | ---: | ---: | ---: |
| Triangle | 1,879.510 / 12.160 | 11.942 / 0.540 | 1,873.656 / 16.932 | 12.228 / 1.198 |
| Type text | 3,840.954 / 68.125 | 3.403 / 1.008 | 3,841.727 / 82.907 | 3.532 / 1.169 |
| Two fields | 282.452 / 1.973 | 2.728 / 0.586 | 281.794 / 3.271 | 2.780 / 0.582 |
| Local | 62.248 / 2.021 | 3.760 / 0.743 | 62.756 / 2.163 | 3.493 / 0.478 |
| Boxed | 96.152 / 2.086 | 11.333 / 1.085 | 96.139 / 0.733 | 10.221 / 0.388 |
| Boxed `is` | 9.402 / 0.288 | 5.134 / 0.319 | 9.410 / 0.556 | 5.271 / 0.393 |
| Boxed `as` | 9.353 / 0.534 | 5.134 / 0.241 | 9.396 / 0.301 | 5.119 / 0.233 |

For comparison, a separate run with `dart compile exe` from Dart SDK
3.14.3 on the same host gave 39,221.597 / 865.381 ms for the triangle
and 1,234.886 / 29.575 ms for the boxed comparison. Both files were
5,715,664 bytes including the Dart runtime.

The same comparison in an ARM64 Linux VM on this host used a Linux build
of dartc. Linux measured from before `fork` through `wait4` and reading
the answer. All eight Linux programs matched the cross-built files byte
for byte on both architectures. The x64 runs used translation and serve
only to check the answers. The very short type text runs mostly measure
startup.

| Linux ARM64 | Before | After | Control | Small classes |
| --- | ---: | ---: | ---: | ---: |
| Triangle | 1,597.822 / 12.245 | 9.392 / 0.504 | 1,604.987 / 20.226 | 9.361 / 0.632 |
| Type text | 3,729.339 / 67.973 | 0.258 / 0.168 | 3,730.937 / 78.734 | 0.242 / 0.208 |
| Local | 55.863 / 5.102 | 1.355 / 0.141 | 54.821 / 5.220 | 1.312 / 0.090 |
| Boxed | 82.329 / 2.408 | 9.400 / 0.515 | 82.495 / 1.974 | 8.813 / 0.370 |

### Instructions and memory

Separate runs with `/usr/bin/time -l` on macOS ARM64 give the median
number of instructions retired in millions and the highest peak RSS in KiB.
The first two rows use three runs per program and the rest use five.

| Program | Instructions before | Instructions after | RSS before | RSS after |
| --- | ---: | ---: | ---: | ---: |
| Triangle | 33,418.182 | 170.770 | 2,128 | 1,504 |
| Type text | 73,391.246 | 10.085 | 2,128 | 1,472 |
| Two fields | 6,015.281 | 10.044 | 2,112 | 1,488 |
| Local | 1,108.755 | 30.727 | 2,128 | 1,520 |
| Boxed | 1,436.096 | 126.792 | 2,128 | 1,536 |
| Boxed `is` | 122.810 | 62.774 | 1,552 | 1,552 |
| Boxed `as` | 122.775 | 66.774 | 1,536 | 1,536 |

The small classes in the triangle loop took 170.772 million instructions
and 1,520 KiB. The gain depends on asking for the type. The existing
`record_list`, `record_map`, `record_set` and `record_sum` programs gave
byte-for-byte identical executables before and after on all three targets.

### Where costs remain

One `Map<Object, int>` with 24 different record shapes can share equality
and hashing. For each `k` from 0 through 23, put `(x0: 0, y: 1)`,
`(x1: 1, y: 2)`, … in a `List<Object>` and a fresh equal key in the map
with value `k`. Sum `keys[xs[i % 24]] ?? -1` for four million lookups.
The answer is 45,999,936. The Linux x64 file went from 55,616 to 28,120
bytes. With 24 small classes it took 28,728 bytes. The medians on macOS
were 39.673, 29.857 and 33.687 ms respectively.

Separate maps still need code for their key types. With 24 maps, each
keyed by a different `({int p0, int y})`, `({int p1, int y})`, …, the
file went from 47,648 to 44,448 bytes. The classes took 37,960 bytes.
For each map insert `(p0: j ^ 0, y: j + 1)`, `(p1: j ^ 1, y: j + 1)`, …
with value `j + 1`, then look up each key and sum the values. Pass the
count and rounds as arguments. With 512 entries and 2,000 rounds the
times were within the spread of the baseline. In both comparisons each
class compares its own two fields and uses the same hash as the record.

Building a program also has a cost. In seven alternating runs of the
self-hosted compilers with an empty cache on macOS, median peak RSS to
compile [medium](../gate/medium.dart) rose from 21,184 to 21,296 KiB.
Its executable used 1,552 KiB in both versions. Compiling the single
map above took 19,184 and 16,944 KiB respectively.

### Native references

These separate runs compare the triangle loop with C and assembly. Each
has 16 samples and uses a copy of the C executable for the control.
macOS uses the [reference runner](../README.md#native-references), which
includes the launch of `/usr/bin/time`. Linux uses the same timing as
above and takes the maximum RSS from `wait4`. Read times within each table.

| macOS ARM64 | File bytes | Text bytes | Time | Spread | Peak RSS |
| --- | ---: | ---: | ---: | ---: | ---: |
| C | 33,600 | 348 | 5.55 ms | 0.478 ms | 1.45 MiB |
| dartc | 49,625 | 16,984 | 11.18 ms | 1.140 ms | 1.47 MiB |
| Assembly | 33,608 | 180 | 10.90 ms | 1.760 ms | 1.44 MiB |
| Control | 33,600 | 348 | 5.61 ms | 1.400 ms | 1.45 MiB |

| Linux ARM64 | File bytes | Text bytes | Time | Spread | Peak RSS |
| --- | ---: | ---: | ---: | ---: | ---: |
| C | 70,520 | 472 | 8.318 ms | 0.472 ms | 1,184 KiB |
| dartc | 23,696 | 17,952 | 8.935 ms | 0.569 ms | 2,064 KiB |
| Assembly | 70,504 | 448 | 8.621 ms | 0.757 ms | 1,184 KiB |
| Control | 70,520 | 472 | 8.293 ms | 0.529 ms | 1,184 KiB |

The dartc loop on ARM64 has a mask, two additions, a comparison and a
branch. There are no allocations or type tests in that loop. Apple Clang
21.0.0 processes eight iterations at a time with vector instructions in
the C control. This accounts for the remaining gap to C on macOS.
GCC 12.2.0 on Linux keeps a scalar loop.

Save the named blocks in one directory. Run these commands from the
repository with `work` set to that directory and `compiler` to the dartc
executable built from the revision under test.

```sh
"$compiler" build "$work/program.dart" -o "$work/program"
"$compiler" build "$work/classes.dart" -o "$work/classes"
case "$(uname -m)" in
  arm64|aarch64) asm=arm64.S ;;
  x86_64) asm=x64.S ;;
esac
case "$(uname -s)" in
  Darwin) set -- clang -O2 -g0 -fwrapv -Wl,-dead_strip ;;
  Linux) set -- gcc -O2 -g0 -fwrapv -ffunction-sections -fdata-sections -Wl,--gc-sections ;;
esac
"$@" -I bench/mechanisms "$work/caller.c" "$work/kernel.c" -o "$work/c"
"$@" -I bench/mechanisms "$work/caller.c" "$work/$asm" -o "$work/assembly"
dart bench/compare.dart --references 9775ffbfe "$work/program" "$work/c" \
  "$work/assembly" "$work/stdout" 32000000
```
