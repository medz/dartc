# Hash maps

One generic function counts how often each key occurs, first for integers
and then for strings, and folds the counts. Equal strings are different
objects. [A map iterates in the order in which its keys were
added](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/collection/linked_hash_map.dart#L18-L20).

The keys are i² modulo the prime 1,021 for i below four times that. The
squares of 0 to 510 differ, and those of i and 1,021 - i are equal. In order
of insertion the counts are therefore 4 and then 8, 510 times. Both types of
key give the same fold.

The entries are in an array in the order of insertion. A table of twice
their capacity finds them by the high bits of a multiplicative hash and
linear probing. Both double when the entries are full. Reading and writing a
count each look the key up, from one computed hash. A string keeps its hash
once it is known. Strings are equal if their lengths and words are. The keys
of the entries differ, so after growth each only looks for an empty slot.
The C has a copy of the function for each type of key, and both lookups
remain in it. The assembly does the same.

## Native measurements

At [a0af40070](https://github.com/medz/dartc/commit/a0af40070) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `4084 1500` | 141 M | 135 M | 1.04 | 39 ms | 43 ms | 0.91 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.4 / 1.4 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 22,120 / 2,124 | 23,472 / 2,508 | 25,792 / 2,760 |
| File | 66,054 / 34,128 | 36,496 / 70,960 | 37,992 / 16,392 |

The lookups of both types of key stay calls of the library, two for each count.
The C has one hash for both.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `4084 1500` | 135 M | 130 M | 0.96 | 40.9 ms | 35.0 ms | 0.86 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 2,124 / 1,828 | 2,508 / 2,100 | 2,760 / 2,380 |
| File | 34,128 / 34,128 | 70,960 / 71,056 | 16,392 / 16,304 |

## Program and expected output

```dart program.dart
// Arguments: 4084 1500

int tally<K>(List<K> keys) {
  final counts = <K, int>{};
  for (final key in keys) {
    counts[key] = (counts[key] ?? 0) + 1;
  }
  var hash = 0;
  for (final count in counts.values) {
    hash = (hash * 31 + count) & 0xffffffff;
  }
  return hash;
}

void main(List<String> args) {
  final n = int.parse(args[0]);
  final rounds = int.parse(args[1]);
  final numbers = [for (var i = 0; i < n; i++) i * i % 1021];
  final names = [for (final number in numbers) 'item $number'];
  var total = 0;
  for (var round = 0; round < rounds; round++) {
    total += tally(numbers) + tally(names);
  }
  print(total);
}
```

```text stdout
266588172000
```

## Common native caller

```c caller.c
#include "caller.h"
/* `units` ends with zeros up to a whole word. A hash of zero is unknown. */
typedef struct String { uint64_t hash; int64_t length; char units[]; } String;
extern int64_t run(Heap *, const int64_t *, String **, int64_t, int64_t);
int main(int argc, char **argv) {
  int64_t n = input(argv[1]), rounds = input(argv[2]);
  Heap heap = reserve();
  int64_t *numbers = take(&heap, n * sizeof(int64_t));
  String **names = take(&heap, n * sizeof(String *));
  for (int64_t i = 0; i < n; i++) {
    char digits[32];
    numbers[i] = i * i % 1021;
    int length = sprintf(digits, "item %lld", (long long)numbers[i]);
    size_t bytes = (length + 7) & ~7;
    names[i] = take(&heap, sizeof(String) + bytes);
    names[i]->length = length;
    memset(names[i]->units, 0, bytes);
    memcpy(names[i]->units, digits, length);
  }
  long long total = run(&heap, numbers, names, n, rounds);
  printf("%lld\n", total);
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <string.h>
/* What takes `named` has a copy for each type of key. */
#define INLINE __attribute__((always_inline)) static inline
typedef struct String { uint64_t hash; int64_t length; char units[]; } String;
typedef union Key { int64_t number; String *name; } Key;
typedef struct Entry { Key key; int64_t count; } Entry;
/* Entries keep the order of insertion. A slot holds the number of an
   entry counted from one, or zero. */
typedef struct Map {
  Entry *entries;
  uint32_t *slots;
  int64_t length, capacity;
  int shift;
} Map;
enum { ratio = 2 };
static uint64_t word(const char *units) {
  uint64_t word;
  memcpy(&word, units, 8);
  return word;
}
/* The high bits of a hash depend on every bit of the key. */
static uint64_t mix(uint64_t hash, uint64_t word) {
  return ((hash << 5 | hash >> 59) ^ word) * 0x9e3779b97f4a7c15;
}
/* Finds the hash of a string that has none. */
static void prepare(String *name) {
  if (name->hash != 0) return;
  uint64_t hash = name->length;
  for (int64_t i = 0; i < name->length; i += 8)
    hash = mix(hash, word(name->units + i));
  name->hash = hash | 1;
}
static uint64_t hash(Key key, bool named) {
  return named ? key.name->hash : mix(0, key.number);
}
static bool same(Key a, Key b, bool named) {
  if (!named || a.name == b.name) return a.number == b.number;
  if (a.name->length != b.name->length) return false;
  for (int64_t i = 0; i < a.name->length; i += 8)
    if (word(a.name->units + i) != word(b.name->units + i)) return false;
  return true;
}
/* The slot with the entry of `key`, or the empty one where it belongs. */
INLINE uint32_t *find(Map *map, Key key, bool named) {
  uint64_t mask = ratio * map->capacity - 1;
  for (uint64_t i = hash(key, named) >> map->shift;; i++) {
    uint32_t *slot = &map->slots[i & mask];
    if (*slot == 0 || same(map->entries[*slot - 1].key, key, named))
      return slot;
  }
}
/* The empty slot where a key without an entry belongs. */
static uint32_t *vacant(Map *map, Key key, bool named) {
  uint64_t mask = ratio * map->capacity - 1;
  uint64_t i = hash(key, named) >> map->shift;
  while (map->slots[i & mask] != 0) i++;
  return &map->slots[i & mask];
}
static void clear(Heap *heap, Map *map) {
  size_t bytes = ratio * map->capacity * sizeof(uint32_t);
  map->slots = memset(take(heap, bytes), 0, bytes);
}
static void grow(Heap *heap, Map *map, bool named) {
  map->entries = widen(heap, map->entries, map->capacity * sizeof(Entry));
  map->capacity *= 2;
  map->shift--;
  clear(heap, map);
  for (int64_t i = 0; i < map->length; i++)
    *vacant(map, map->entries[i].key, named) = i + 1;
}
INLINE int64_t get(Map *map, Key key, bool named) {
  uint32_t entry = *find(map, key, named);
  return entry == 0 ? 0 : map->entries[entry - 1].count;
}
INLINE void put(Heap *heap, Map *map, Key key, int64_t count, bool named) {
  uint32_t *slot = find(map, key, named);
  if (*slot != 0) {
    map->entries[*slot - 1].count = count;
    return;
  }
  if (map->length == map->capacity) {
    grow(heap, map, named);
    slot = vacant(map, key, named);
  }
  map->entries[map->length++] = (Entry){key, count};
  *slot = map->length;
}
INLINE int64_t tally(Heap heap, const Key *keys, int64_t n, bool named) {
  Map counts = {take(&heap, 8 * sizeof(Entry)), NULL, 0, 8, 60};
  clear(&heap, &counts);
  for (int64_t i = 0; i < n; i++) {
    Key key = keys[i];
    if (named) prepare(key.name);
    put(&heap, &counts, key, get(&counts, key, named) + 1, named);
  }
  int64_t hash = 0;
  for (int64_t i = 0; i < counts.length; i++)
    hash = (hash * 31 + counts.entries[i].count) & 0xffffffff;
  return hash;
}
int64_t run(Heap *heap, const Key *numbers, const Key *names, int64_t n,
            int64_t rounds) {
  int64_t total = 0;
  for (int64_t round = 0; round < rounds; round++) {
    total += tally(*heap, numbers, n, false);
    total += tally(*heap, names, n, true);
  }
  return total;
}
```

## AArch64

```asm arm64.S
#include "control.h"
/* x19 heap, x20 next key, x21 end of the keys, x22 entries, x23 slots,
   x24 length, x25 capacity, x26 shift, x27 multiplier. x4 is the number of
   slots less one, x5 where the search for the key starts, x9 the key, x10
   its count. The copy of the heap that a tally takes from is at sp + 96. */

/* Sets x5 for the key in x9. */
.macro start named
  .if \named
  ldr x11, [x9]
  cbnz x11, 1f
  bl Lhash
1:
  .else
  mul x11, x9, x27
  .endif
  lsr x5, x11, x26
.endm

/* Leaves in x12 the index of the slot with the entry of x9, or of the empty
   one where it belongs, and in w13 what the slot holds. x14 is then the end
   of the entry. Changes x0 to x3, x11 and x15 to x17. */
.macro find named
  sub x11, x5, #1
2:
  add x11, x11, #1
  and x12, x11, x4
  ldr w13, [x23, x12, lsl #2]
  cbz w13, 4f
  add x14, x22, x13, lsl #4
  ldr x15, [x14, #-16]
  cmp x15, x9
  .if \named
  b.eq 4f
  ldr x16, [x9, #8]
  ldr x17, [x15, #8]
  cmp x16, x17
  b.ne 2b
  cbz x16, 4f
  add x0, x9, #16
  add x1, x15, #16
  add x17, x0, x16
3:
  ldr x2, [x0], #8
  ldr x3, [x1], #8
  cmp x2, x3
  b.ne 2b
  cmp x0, x17
  b.lo 3b
  .else
  b.ne 2b
  .endif
4:
.endm

/* Leaves in x12 the index of the empty slot where the key in x11 belongs,
   which has no entry. The hash of a string is known. Changes x11 and w13. */
.macro vacant named
  .if \named
  ldr x11, [x11]
  .else
  mul x11, x11, x27
  .endif
  lsr x11, x11, x26
5:
  and x12, x11, x4
  add x11, x11, #1
  ldr w13, [x23, x12, lsl #2]
  cbnz w13, 5b
.endm

/* Counts the keys from x20 to x21. Returns the hash of the counts. */
.macro tally named
  stp x29, x30, [sp, #-128]!
  mov x29, sp
  ldp x22, x8, [x19]
  sub x9, x8, x22
  cmp x9, #192
  b.lo Lexhausted
  add x23, x22, #128
  add x9, x22, #192
  stp x9, x8, [sp, #96]
  stp xzr, xzr, [x23]
  stp xzr, xzr, [x23, #16]
  stp xzr, xzr, [x23, #32]
  stp xzr, xzr, [x23, #48]
  mov x24, #0
  mov x25, #8
  mov x26, #60
  mov x4, #15
  cmp x20, x21
  b.hs 18f
11:
  ldr x9, [x20], #8
  start \named
  find \named
  mov x10, #0
  cbz w13, 12f
  ldr x10, [x14, #-8]
12:
  add x10, x10, #1
  find \named
  cbz w13, 13f
  str x10, [x14, #-8]
  b 17f
13:
  cmp x24, x25
  b.ne 16f
  /* The entries move to twice the room, then all enter new slots. */
  stp x9, x10, [sp, #112]
  add x0, sp, #96
  mov x1, x22
  lsl x2, x25, #4
  bl NAME(widen)
  mov x22, x0
  lsl x25, x25, #1
  sub x26, x26, #1
  lsl x4, x25, #1
  sub x4, x4, #1
  ldp x23, x8, [sp, #96]
  sub x8, x8, x23
  lsl x9, x25, #3
  cmp x8, x9
  b.lo Lexhausted
  add x9, x23, x9
  str x9, [sp, #96]
  mov x8, x23
14:
  stp xzr, xzr, [x8], #16
  cmp x8, x9
  b.ne 14b
  mov x8, #0
15:
  ldr x11, [x22, x8]
  vacant \named
  add x8, x8, #16
  lsr x13, x8, #4
  str w13, [x23, x12, lsl #2]
  cmp x13, x24
  b.ne 15b
  ldp x9, x10, [sp, #112]
  mov x11, x9
  vacant \named
16:
  add x14, x22, x24, lsl #4
  stp x9, x10, [x14]
  add x24, x24, #1
  str w24, [x23, x12, lsl #2]
17:
  cmp x20, x21
  b.lo 11b
18:
  mov w0, #0
  cbz x24, 20f
19:
  ldr w8, [x22, #8]
  add x22, x22, #16
  sub w8, w8, w0
  add w0, w8, w0, lsl #5
  subs x24, x24, #1
  b.ne 19b
20:
  ldp x29, x30, [sp], #128
  ret
.endm

.p2align 2
/* Finds the hash of the string x9, which has none, in x11. */
Lhash:
  ldr x11, [x9, #8]
  add x0, x9, #16
  add x1, x0, x11
  b 2f
1:
  ldr x2, [x0], #8
  eor x11, x2, x11, ror #59
  mul x11, x11, x27
2:
  cmp x0, x1
  b.lo 1b
  orr x11, x11, #1
  str x11, [x9]
  ret
Lnumbers:
  tally 0
Lnames:
  tally 1
.globl NAME(run)
NAME(run):
  stp x29, x30, [sp, #-144]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  stp x21, x22, [sp, #32]
  stp x23, x24, [sp, #48]
  stp x25, x26, [sp, #64]
  stp x27, x28, [sp, #80]
  stp x1, x2, [sp, #96]
  stp x3, x4, [sp, #112]
  mov x19, x0
  mov x28, #0
  mov x27, #0x7c15
  movk x27, #0x7f4a, lsl #16
  movk x27, #0x79b9, lsl #32
  movk x27, #0x9e37, lsl #48
  cmp x4, #0
  b.le 2f
1:
  ldr x20, [sp, #96]
  ldr x8, [sp, #112]
  add x21, x20, x8, lsl #3
  bl Lnumbers
  add x28, x28, x0
  ldr x20, [sp, #104]
  ldr x8, [sp, #112]
  add x21, x20, x8, lsl #3
  bl Lnames
  add x28, x28, x0
  ldr x8, [sp, #120]
  subs x8, x8, #1
  str x8, [sp, #120]
  b.ne 1b
2:
  mov x0, x28
  ldp x19, x20, [sp, #16]
  ldp x21, x22, [sp, #32]
  ldp x23, x24, [sp, #48]
  ldp x25, x26, [sp, #64]
  ldp x27, x28, [sp, #80]
  ldp x29, x30, [sp], #144
  ret
Lexhausted:
  bl NAME(exhausted)
```

## System V AMD64

```asm x64.S
#include "control.h"
/* rbx entries, rbp slots, r12 next key, r13 end of the keys, r14 length,
   r15 capacity, r9 number of slots less one, r10 the key, r11 its count,
   and r8 the multiplier for numbers. The stack holds the copy of the heap
   that a tally takes from, the shift, the key and count while the map
   grows, and where the search for the key starts. */

/* Finds that start for the key in r10. */
.macro start named
  .if \named
  mov (%r10), %rax
  test %rax, %rax
  jne 1f
  call .Lhash
1:
  .else
  mov %r10, %rax
  imul %r8, %rax
  .endif
  mov 16(%rsp), %ecx
  shr %cl, %rax
  mov %rax, 40(%rsp)
.endm

/* Leaves in rdx the index of the slot with the entry of r10, or of the
   empty one where it belongs, and in rsi the end of the entry, or zero.
   Changes rax, rcx, rdi and for names r8. */
.macro find named
  mov 40(%rsp), %rax
  dec %rax
2:
  inc %rax
  mov %rax, %rdx
  and %r9, %rdx
  mov (%rbp,%rdx,4), %esi
  test %esi, %esi
  je 4f
  shl $4, %rsi
  add %rbx, %rsi
  mov -16(%rsi), %rdi
  cmp %r10, %rdi
  .if \named
  je 4f
  mov 8(%rdi), %rcx
  cmp 8(%r10), %rcx
  jne 2b
  test %rcx, %rcx
  je 4f
  xor %r8d, %r8d
3:
  mov 16(%rdi,%r8), %rcx
  cmp 16(%r10,%r8), %rcx
  jne 2b
  add $8, %r8
  cmp 8(%r10), %r8
  jl 3b
  .else
  jne 2b
  .endif
4:
.endm

/* Leaves in rdx the index of the empty slot where the key in rax belongs,
   which has no entry. The hash of a string is known, and the shift is in
   ecx. Changes rax. */
.macro vacant named
  .if \named
  mov (%rax), %rax
  .else
  imul %r8, %rax
  .endif
  shr %cl, %rax
5:
  mov %rax, %rdx
  and %r9, %rdx
  inc %rax
  cmpl $0, (%rbp,%rdx,4)
  jne 5b
.endm

/* Counts the keys from r12 to r13. Returns the hash of the counts. */
.macro tally named
  sub $56, %rsp
  mov (%rdi), %rbx
  mov 8(%rdi), %rcx
  mov %rcx, %rax
  sub %rbx, %rax
  cmp $192, %rax
  jb .Lexhausted
  lea 128(%rbx), %rbp
  lea 192(%rbx), %rax
  mov %rax, (%rsp)
  mov %rcx, 8(%rsp)
  pxor %xmm0, %xmm0
  movdqu %xmm0, (%rbp)
  movdqu %xmm0, 16(%rbp)
  movdqu %xmm0, 32(%rbp)
  movdqu %xmm0, 48(%rbp)
  xor %r14d, %r14d
  mov $8, %r15d
  mov $15, %r9d
  movl $60, 16(%rsp)
  .ifeq \named
  movabs $0x9e3779b97f4a7c15, %r8
  .endif
  cmp %r13, %r12
  jae 18f
11:
  mov (%r12), %r10
  add $8, %r12
  start \named
  find \named
  xor %r11d, %r11d
  test %rsi, %rsi
  je 12f
  mov -8(%rsi), %r11
12:
  inc %r11
  find \named
  test %rsi, %rsi
  je 13f
  mov %r11, -8(%rsi)
  jmp 17f
13:
  cmp %r15, %r14
  jne 16f
  /* The entries move to twice the room, then all enter new slots. */
  mov %r10, 24(%rsp)
  mov %r11, 32(%rsp)
  mov %rsp, %rdi
  mov %rbx, %rsi
  mov %r15, %rdx
  shl $4, %rdx
  call NAME(widen)
  mov %rax, %rbx
  add %r15, %r15
  lea -1(%r15,%r15), %r9
  decl 16(%rsp)
  mov (%rsp), %rbp
  mov 8(%rsp), %rax
  sub %rbp, %rax
  lea (,%r15,8), %rdx
  cmp %rdx, %rax
  jb .Lexhausted
  add %rbp, %rdx
  mov %rdx, (%rsp)
  pxor %xmm0, %xmm0
  mov %rbp, %rax
14:
  movdqu %xmm0, (%rax)
  add $16, %rax
  cmp %rdx, %rax
  jne 14b
  .ifeq \named
  movabs $0x9e3779b97f4a7c15, %r8
  .endif
  mov 16(%rsp), %ecx
  mov %rbx, %rsi
  xor %edi, %edi
15:
  mov (%rsi), %rax
  vacant \named
  add $16, %rsi
  inc %rdi
  mov %edi, (%rbp,%rdx,4)
  cmp %r14, %rdi
  jne 15b
  mov 24(%rsp), %r10
  mov 32(%rsp), %r11
  mov %r10, %rax
  vacant \named
16:
  mov %r14, %rax
  shl $4, %rax
  mov %r10, (%rbx,%rax)
  mov %r11, 8(%rbx,%rax)
  inc %r14
  mov %r14d, (%rbp,%rdx,4)
17:
  cmp %r13, %r12
  jb 11b
18:
  xor %eax, %eax
  test %r14, %r14
  je 20f
19:
  imul $31, %eax, %eax
  add 8(%rbx), %eax
  add $16, %rbx
  dec %r14
  jne 19b
20:
  add $56, %rsp
  ret
.endm

.p2align 4
/* Finds the hash of the string r10, which has none, in rax. */
.Lhash:
  movabs $0x9e3779b97f4a7c15, %r8
  mov 8(%r10), %rax
  lea 16(%r10), %rcx
  lea (%rcx,%rax), %rdx
  jmp 2f
1:
  rol $5, %rax
  xor (%rcx), %rax
  imul %r8, %rax
  add $8, %rcx
2:
  cmp %rdx, %rcx
  jb 1b
  or $1, %rax
  mov %rax, (%r10)
  ret
.p2align 4
.Lnumbers:
  tally 0
.p2align 4
.Lnames:
  tally 1
/* The stack holds heap, numbers, names, n, rounds and the total. */
.p2align 4
.globl NAME(run)
NAME(run):
  push %rbx
  push %rbp
  push %r12
  push %r13
  push %r14
  push %r15
  sub $56, %rsp
  mov %rdi, (%rsp)
  mov %rsi, 8(%rsp)
  mov %rdx, 16(%rsp)
  mov %rcx, 24(%rsp)
  mov %r8, 32(%rsp)
  movq $0, 40(%rsp)
  test %r8, %r8
  jle 2f
1:
  mov (%rsp), %rdi
  mov 8(%rsp), %r12
  mov 24(%rsp), %rax
  lea (%r12,%rax,8), %r13
  call .Lnumbers
  add %rax, 40(%rsp)
  mov (%rsp), %rdi
  mov 16(%rsp), %r12
  mov 24(%rsp), %rax
  lea (%r12,%rax,8), %r13
  call .Lnames
  add %rax, 40(%rsp)
  decq 32(%rsp)
  jne 1b
2:
  mov 40(%rsp), %rax
  add $56, %rsp
  pop %r15
  pop %r14
  pop %r13
  pop %r12
  pop %rbp
  pop %rbx
  ret
.Lexhausted:
  call NAME(exhausted)
```
