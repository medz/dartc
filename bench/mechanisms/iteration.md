# Loops over iterables

One function adds up what [an iterator](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/iterator.dart#L35-L60)
gives, for a growable list (`list`) and for a class of the program (`custom`),
and stops at a limit (`early`). [A loop asks for one value after the
other](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L18547-L18565).

The numbers are 0 to 999, and 0 to 2 up to the limit of `early`, which add up
to 499,500 and 3 in each round.

The C calls the iterator of the program through pointers and keeps it on the
stack. The one of a list looks at the length in each step, since a change of
it is an error.

## Native measurements

At [15e37814d](https://github.com/medz/dartc/commit/15e37814d) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `list 200000` | 492 M | 623 M | 0.79 | 142 ms | 225 ms | 0.63 |
| `custom 100000` | 711 M | 709 M | 1.00 | 197 ms | 196 ms | 1.01 |
| `early 20000000` | 209 M | 566 M | 0.37 | 59.0 ms | 156 ms | 0.38 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 1.9 / 1.2 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 18,224 / 844 | 19,568 / 1,132 | 21,200 / 1,002 |
| File | 49,641 / 34,016 | 31,376 / 71,128 | 32,616 / 16,432 |

Both follow an iterator, and dartc has its calls inlined in the loop. Where the
type of what the loop goes through is `List`, there is
[no iterator](../../ARCHITECTURE.md#lists) for the lists of dartc.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `list 200000` | 625 M | 612 M | 0.98 | 227 ms | 171 ms | 0.75 |
| `custom 100000` | 710 M | 308 M | 0.43 | 198 ms | 85.4 ms | 0.43 |
| `early 20000000` | 567 M | 348 M | 0.61 | 159 ms | 96.4 ms | 0.61 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 844 / 584 | 1,132 / 828 | 1,002 / 778 |
| File | 34,024 / 33,880 | 71,128 / 71,080 | 16,432 / 16,232 |

The assembly keeps the state of an iterator in registers. The C of `custom` and
`early` keeps it on the stack, and each step waits for the store of the last.
All calls through pointers remain, so a step of `list` is bound by its three
taken branches in both.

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

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
Loutside:
  bl NAME(outside)
/* An iterator is in registers: x9 its code, x10 its position, x11 its count.
   x12 names what it goes over and x13 the values of a list. The next element
   is in x0, and the flags say equal at the end. */
Lelements:
  adr x9, Lnext_element
  mov x10, #0
  ldp x11, x13, [x12, #8]
  ret
Lnext_element:
  ldr x14, [x12, #8]
  cmp x14, x11
  b.ne Loutside
  cmp x10, x11
  b.eq 1f
  ldr x0, [x13, x10, lsl #3]
  add x10, x10, #1
1:
  ret
Lnumbers:
  adr x9, Lnext_number
  mov x10, #0
  ldr x11, [x12, #8]
  ret
Lnext_number:
  cmp x10, x11
  mov x0, x10
  cinc x10, x10, ne
  ret
.globl NAME(run_custom)
NAME(run_custom):
  mov x3, x2
  mov x2, x1
  mov x1, x0
  adr x8, Lnumbers
  b 1f
.globl NAME(run_list)
NAME(run_list):
  adr x8, Lelements
1:
  stp x29, x30, [sp, #-48]!
  mov x29, sp
  stp x8, x1, [sp, #16]
  str x0, [sp, #32]
  add x12, sp, #16
  mov x4, #0
  cmp x3, #0
  b.le Ldone
Lround:
  ldr x8, [x12]
  blr x8
  b Lnext
Lstep:
  add x4, x4, x0
Lnext:
  blr x9
  ccmp x0, x2, #4, ne
  b.ne Lstep
  subs x3, x3, #1
  b.ne Lround
Ldone:
  mov x0, x4
  ldp x29, x30, [sp], #48
  ret
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
/* An iterator is in registers: r8 its code, r9 its position, r10 its count.
   r11 names what it goes over and rdi the values of a list. The next element
   is in rax, and the flags say equal at the end. */
.Lelements:
  lea .Lnext_element(%rip), %r8
  xor %r9d, %r9d
  mov 8(%r11), %r10
  mov 16(%r11), %rdi
  ret
.p2align 4
.Lnext_element:
  cmp %r10, 8(%r11)
  jne outside
  cmp %r10, %r9
  je 1f
  mov (%rdi,%r9,8), %rax
  lea 1(%r9), %r9
1:
  ret
.Lnumbers:
  lea .Lnext_number(%rip), %r8
  xor %r9d, %r9d
  mov 8(%r11), %r10
  ret
.p2align 4
.Lnext_number:
  mov %r9, %rax
  cmp %r10, %r9
  lea 1(%r9), %r9
  ret
.globl NAME(run_custom)
NAME(run_custom):
  mov %rdx, %rcx
  mov %rsi, %rdx
  mov %rdi, %rsi
  lea .Lnumbers(%rip), %rax
  jmp 1f
.globl NAME(run_list)
NAME(run_list):
  lea .Lelements(%rip), %rax
1:
  sub $24, %rsp
  mov %rax, (%rsp)
  mov %rsi, 8(%rsp)
  mov %rdi, 16(%rsp)
  mov %rsp, %r11
  xor %esi, %esi
  test %rcx, %rcx
  jle .Ldone
.Lround:
  call *(%r11)
  jmp .Lnext
.p2align 4
.Lstep:
  add %rax, %rsi
.Lnext:
  call *%r8
  je .Lend
  cmp %rdx, %rax
  jne .Lstep
.Lend:
  dec %rcx
  jne .Lround
.Ldone:
  mov %rsi, %rax
  add $24, %rsp
  ret
```
