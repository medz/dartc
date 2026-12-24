# Prefixes of strings

[`startsWith`](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/string.dart#L279-L305) takes a String or
any other `Pattern`, which it asks for
[a match at the start](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/pattern.dart#L39-L55). The
pattern is known only as a `Pattern`.

Eight texts of 65 characters differ in the first and in the last one. A
prefix of the last text is refused by the others at once (`early`), and one
that begins after the first character only at its end (`full`), so an eighth
of the calls matches. The empty prefix (`empty`) always matches. A class of
the program looks at one character (`custom`) and matches an eighth.

The C tells the two kinds of pattern apart by a tag and calls the matcher of
the program through a pointer. The texts are built before the loop.

## Native measurements

At [b5d3b05fd](https://github.com/medz/dartc/commit/b5d3b05fd) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `early 80000000` | 723 M | 639 M | 1.13 | 201 ms | 148 ms | 1.36 |
| `full 40000000` | 589 M | 452 M | 1.30 | 165 ms | 98 ms | 1.68 |
| `empty 80000000` | 567 M | 807 M | 0.70 | 158 ms | 225 ms | 0.70 |
| `custom 40000000` | 189 M | 127 M | 1.49 | 52 ms | 35 ms | 1.49 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 1.2 / 1.2 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 18,664 / 2,948 | 20,016 / 1,308 | 21,632 / 1,155 |
| File | 49,635 / 34,120 | 32,144 / 71,008 | 33,368 / 16,384 |

Each comparison is a call that first tests the width of both texts, and the C
knows that they have one byte per unit. It reads two words at a time and the
last two again. `custom` tests the width twice, for the length and for the unit,
and reads the list and the class of the pattern again in each round, since a
prefix that is a text is a call. No object is made to be compared with null. The
`full` loop costs 8% more on macOS if the code before it moves it by four bytes.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `early 80000000` | 641 M | 351 M | 0.55 | 148 ms | 98.1 ms | 0.66 |
| `full 40000000` | 452 M | 378 M | 0.84 | 97.1 ms | 105 ms | 1.08 |
| `empty 80000000` | 807 M | 407 M | 0.50 | 226 ms | 113 ms | 0.50 |
| `custom 40000000` | 127 M | 126 M | 1.00 | 34.9 ms | 34.3 ms | 0.98 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 2,948 / 2,864 | 1,308 / 1,160 | 1,155 / 1,022 |
| File | 34,120 / 34,008 | 71,008 / 71,072 | 16,384 / 16,232 |

The assembly compares short texts in place, where the C calls `memcmp`, and
begins with the first unit, which tells most of them apart. On Linux the call is
as good for the 64 units of `full`. `custom` is the same call through a pointer.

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

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
Loutside:
  bl NAME(outside)
/* x0 to x3 are the texts, the start, the rounds left and the sum, x4 the
   round. x5 and x6 are the length and units of a text, x7 is its rest. x8 is
   the code of a class or zero, and x9 its unit. For a text x9 and x10 are the
   length and units. */
Lmatch_unit:
  cbz x7, 1f
  ldrb w11, [x6, x1]
  cmp w11, w9
  cinc x3, x3, eq
1:
  ret
.globl NAME(count_text)
NAME(count_text):
  mov x9, x1
  mov x10, x2
  mov x1, x3
  mov x2, x4
  mov x8, #0
  b Lcount
.globl NAME(count_unit)
NAME(count_unit):
  and w9, w1, #255
  mov x1, x2
  mov x2, x3
  adr x8, Lmatch_unit
Lcount:
  stp x29, x30, [sp, #-16]!
  mov x29, sp
  mov x3, #0
  mov x4, #0
  cmp x2, #0
  b.le Ldone
  tbnz x1, #63, Loutside
Lround:
  and x11, x4, #7
  add x11, x0, x11, lsl #4
  ldp x5, x6, [x11]
  subs x7, x5, x1
  b.lt Loutside
  cbz x8, Ltext
  blr x8
Lnext:
  add x4, x4, #1
  cmp x4, x2
  b.ne Lround
Ldone:
  mov x0, x3
  ldp x29, x30, [sp], #16
  ret
Ltext:
  cmp x9, x7
  b.gt Lnext
  add x11, x6, x1
  mov x12, x10
  subs x13, x9, #16
  b.lo Lshort
  mov w5, #16
/* The last sixteen units of a length that is no multiple are read again. */
1:
  ldp x14, x15, [x11]
  ldp x16, x17, [x12]
  cmp x14, x16
  ccmp x15, x17, #0, eq
  b.ne Lnext
  cbz x13, Lsame
  cmp x13, #16
  csel x14, x13, x5, lo
  add x11, x11, x14
  add x12, x12, x14
  sub x13, x13, x14
  b 1b
Lsame:
  add x3, x3, #1
  b Lnext
Lshort:
  mov x13, #0
3:
  cmp x13, x9
  b.eq Lsame
  ldrb w14, [x11, x13]
  ldrb w15, [x10, x13]
  add x13, x13, #1
  cmp w14, w15
  b.eq 3b
  b Lnext
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
/* rdi, rsi and rdx are the texts, the start and the rounds, rax is the sum and
   rcx the round. r8 is the code of a class or zero, and r9 its unit. For a
   text r9 and r10 are the length and units. r11 is the rest of a text and rbx
   where it begins. */
.Lmatch_unit:
  test %r11, %r11
  je 1f
  cmp %r9b, (%rbx)
  jne 1f
  inc %rax
1:
  ret
.globl NAME(count_text)
NAME(count_text):
  mov %rsi, %r9
  mov %rdx, %r10
  mov %rcx, %rsi
  mov %r8, %rdx
  xor %r8d, %r8d
  jmp .Lcount
.globl NAME(count_unit)
NAME(count_unit):
  mov %rsi, %r9
  mov %rdx, %rsi
  mov %rcx, %rdx
  lea .Lmatch_unit(%rip), %r8
.Lcount:
  push %rbx
  push %rbp
  push %r12
  xor %eax, %eax
  xor %ecx, %ecx
  test %rdx, %rdx
  jle .Ldone
  test %rsi, %rsi
  js .Loutside
.p2align 4
.Lround:
  mov %ecx, %ebp
  and $7, %ebp
  shl $4, %ebp
  mov (%rdi,%rbp), %r11
  sub %rsi, %r11
  jl .Loutside
  mov 8(%rdi,%rbp), %rbx
  add %rsi, %rbx
  test %r8, %r8
  je .Ltext
  call *%r8
.Lnext:
  inc %rcx
  cmp %rdx, %rcx
  jne .Lround
.Ldone:
  pop %r12
  pop %rbp
  pop %rbx
  ret
.p2align 4
.Ltext:
  cmp %r11, %r9
  jg .Lnext
  xor %ebp, %ebp
  mov %r9, %r11
  sub $16, %r11
  jb .Lshort
/* The last sixteen units of a length that is no multiple are read again. */
1:
  movdqu (%rbx,%rbp), %xmm0
  movdqu (%r10,%rbp), %xmm1
  pcmpeqb %xmm1, %xmm0
  pmovmskb %xmm0, %r12d
  cmp $0xffff, %r12d
  jne .Lnext
  cmp %r11, %rbp
  je .Lsame
  add $16, %rbp
  cmp %r11, %rbp
  cmova %r11, %rbp
  jmp 1b
.Lsame:
  inc %rax
  jmp .Lnext
.Lshort:
  cmp %r9, %rbp
  je .Lsame
  movzbl (%rbx,%rbp), %r12d
  cmp (%r10,%rbp), %r12b
  jne .Lnext
  inc %rbp
  jmp .Lshort
.Loutside:
  call outside
```
