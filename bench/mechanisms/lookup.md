# Lookup, growth and iteration of a map

[Counting](maps.md) mixes these, and here each is alone. A thousand even
numbers are asked for odd ones (`miss`), which leaves the length 1,000. A
class of the program has eight hashes for 64 keys (`collide`), and every key
is found by an equal one, whose number is its value: 2,016 for all 64. A map
grows from nothing to 1,000 entries in each round (`grow`). The values 0 to 999
of one are added up in [the order of
insertion](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/collection/linked_hash_map.dart#L18-L20)
(`iterate`).

The C has [one table](table.h) for all of them, with the hash and the equality
of each type of key compiled in. Iteration looks at the length in each step,
since a change of it is an error. Nothing tells the C compiler that the map
stays the same between two rounds, or it would add up the values once.

## Native measurements

At [d61a34454](https://github.com/medz/dartc/commit/d61a34454) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `miss 100000000` | 625 M | 252 M | 2.48 | 172 ms | 99 ms | 1.73 |
| `collide 20000000` | 359 M | 210 M | 1.71 | 97 ms | 55 ms | 1.77 |
| `grow 20000` | 298 M | 132 M | 2.26 | 76 ms | 37 ms | 2.05 |
| `iterate 200000` | 245 M | 135 M | 1.81 | 66 ms | 50 ms | 1.33 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 1.3 / 1.3 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 21,652 / 4,016 | 23,008 / 4,020 | 24,912 / 3,893 |
| File | 66,057 / 34,248 | 35,984 / 71,296 | 37,240 / 16,560 |

Both compilers of C add up `iterate` with vectors, as its array has no gaps. The
map of dartc compares its index with the end of a run of keys of which none was
removed, and adds one value at a time. `miss` calls a search
that all lookups share. It reads one cell first, and the fields that only a used
cell needs after that. Reading all of them first took 726 M cycles. The C takes
637 M cycles when its search is a call too, and 188 M for `grow`. The place of
the search counts as well: the same instructions take 555 M cycles for `miss`
and 280 M for `grow` where the functions start some bytes further. An absent key comes back with its
hash, and one that finds the table full gets its cell with the others.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `miss 100000000` | 255 M | 262 M | 1.02 | 100 ms | 70.8 ms | 0.71 |
| `collide 20000000` | 213 M | 185 M | 0.87 | 55.5 ms | 50.1 ms | 0.90 |
| `grow 20000` | 133 M | 119 M | 0.90 | 37.4 ms | 31.1 ms | 0.83 |
| `iterate 200000` | 136 M | 106 M | 0.78 | 50.6 ms | 28.2 ms | 0.56 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 4,016 / 3,624 | 4,020 / 3,812 | 3,893 / 3,589 |
| File | 34,248 / 34,296 | 71,296 / 71,336 | 16,560 / 16,552 |

The assembly replaces the loops and shares the rest of the C. A step of a probe
is the same, so `miss` is too. `collide` compares the keys without a call,
`grow` puts an entry in a new table without a comparison, as all keys differ,
and `iterate` adds up both columns of the entries without taking them apart.

The C of both tables was measured again when the assembly was written.

## Program and expected output

```dart program.dart
// Arguments: miss 100000000
// Arguments: collide 20000000
// Arguments: grow 20000
// Arguments: iterate 200000

final class Key(final int id) {
  @override
  bool operator ==(Object other) => other is Key && other.id == id;

  @override
  int get hashCode => id & 7;
}

int miss(int n) {
  final map = {for (var i = 0; i < 1000; i++) 2 * i: i};
  var found = map.length;
  for (var i = 0; i < n; i++) {
    if (map.containsKey(2 * (i & 511) + 1)) found++;
  }
  return found;
}

int collide(int n) {
  final map = {for (var i = 0; i < 64; i++) Key(i): i};
  final keys = [for (var i = 0; i < 64; i++) Key(i)];
  var total = 0;
  for (var i = 0; i < n; i++) {
    total += map[keys[i & 63]] ?? 0;
  }
  return total;
}

int grow(int rounds) {
  var total = 0;
  for (var round = 0; round < rounds; round++) {
    final map = <int, int>{};
    for (var i = 0; i < 1000; i++) {
      map[i] = i;
    }
    total += map.length;
  }
  return total;
}

int iterate(int rounds) {
  final map = {for (var i = 0; i < 1000; i++) i: i};
  var total = 0;
  for (var round = 0; round < rounds; round++) {
    for (final value in map.values) {
      total += value;
    }
  }
  return total;
}

void main(List<String> args) {
  final n = int.parse(args[1]);
  print(switch (args[0]) {
    'miss' => miss(n),
    'collide' => collide(n),
    'grow' => grow(n),
    _ => iterate(n),
  });
}
```

```text stdout.miss
1000
```

```text stdout.collide
630000000
```

```text stdout.grow
20000000
```

```text stdout.iterate
99900000000
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t miss(Heap *, int64_t), collide(Heap *, int64_t);
extern int64_t grow(Heap *, int64_t), iterate(Heap *, int64_t);
int main(int argc, char **argv) {
  Heap heap = reserve();
  int64_t n = input(argv[2]);
  int64_t (*run)(Heap *, int64_t) = argv[1][0] == 'm' ? miss
      : argv[1][0] == 'c' ? collide : argv[1][0] == 'g' ? grow : iterate;
  printf("%lld\n", (long long)run(&heap, n));
  return 0;
}
```

## C

```c kernel.c
#include "table.h"
typedef struct Key { int64_t id; } Key;
static uint64_t key_hash(int64_t key) { return ((Key *)key)->id & 7; }
static bool key_same(int64_t a, int64_t b) {
  return ((Key *)a)->id == ((Key *)b)->id;
}
static const Keys keyed = {key_hash, key_same};
static Key *new_key(Heap *heap, int64_t id) {
  Key *key = take(heap, sizeof(Key));
  key->id = id;
  return key;
}
HOT int64_t misses(const Table *map, int64_t n) {
  int64_t found = 0;
  for (int64_t i = 0; i < n; i++)
    found += lookup(map, 2 * (i & 511) + 1, words) != NULL;
  return found;
}
int64_t miss(Heap *heap, int64_t n) {
  Table map = new_table(heap);
  for (int64_t i = 0; i < 1000; i++) insert(heap, &map, 2 * i, i, words);
  return map.length + misses(&map, n);
}
HOT int64_t values_of(const Table *map, Key *const *keys, int64_t n) {
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++) {
    Entry *entry = lookup(map, (int64_t)keys[i & 63], keyed);
    if (entry) total += entry->value;
  }
  return total;
}
int64_t collide(Heap *heap, int64_t n) {
  Table map = new_table(heap);
  Key *keys[64];
  for (int64_t i = 0; i < 64; i++) {
    insert(heap, &map, (int64_t)new_key(heap, i), i, keyed);
    keys[i] = new_key(heap, i);
  }
  return values_of(&map, keys, n);
}
HOT int64_t grown(Heap heap) {
  Table map = new_table(&heap);
  for (int64_t i = 0; i < 1000; i++) insert(&heap, &map, i, i, words);
  return map.length;
}
int64_t grow(Heap *heap, int64_t rounds) {
  int64_t total = 0;
  for (int64_t round = 0; round < rounds; round++) total += grown(*heap);
  return total;
}
HOT int64_t sum(const Table *map) {
  int64_t total = 0, length = map->length;
  for (int64_t i = 0; i < length; i++) {
    if (map->length != length) outside();
    total += map->entries[i].value;
  }
  return total;
}
int64_t iterate(Heap *heap, int64_t rounds) {
  Table map = new_table(heap);
  for (int64_t i = 0; i < 1000; i++) insert(heap, &map, i, i, words);
  int64_t total = 0;
  for (int64_t round = 0; round < rounds; round++) {
    __asm__ volatile("" : : "r"(&map) : "memory");
    total += sum(&map);
  }
  return total;
}
```

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
.macro MULTIPLIER to
  movz \to, #0x7c15
  movk \to, #0x7f4a, lsl #16
  movk \to, #0x79b9, lsl #32
  movk \to, #0x9e37, lsl #48
.endm
/* Of the map at x0, x8 and x9 are the entries, counted from one, and the
   slots, x10 is the shift of a hash and x11 the mask of a slot. */
.macro TABLE
  ldp x8, x9, [x0]
  ldr x11, [x0, #24]
  ldr w10, [x0, #32]
  sub x8, x8, #16
  lsl x11, x11, #1
  sub x11, x11, #1
  MULTIPLIER x12
.endm
/* x13 is the round, x14 the key, x15 a slot. */
.globl NAME(misses)
NAME(misses):
  TABLE
  mov x0, #0
  mov x13, #0
  cmp x1, #0
  b.le 5f
1:
  ubfiz x14, x13, #1, #9
  orr x14, x14, #1
  mul x15, x14, x12
  lsr x15, x15, x10
  ldr w16, [x9, x15, lsl #2]
  cbnz w16, 3f
2:
  add x13, x13, #1
  cmp x13, x1
  b.ne 1b
  ret
3:
  add x17, x8, x16, lsl #4
  ldr x17, [x17]
  cmp x17, x14
  b.eq 4f
  add x15, x15, #1
  and x15, x15, x11
  ldr w16, [x9, x15, lsl #2]
  cbnz w16, 3b
  b 2b
4:
  add x0, x0, #1
  b 2b
5:
  ret
/* x1 are the keys and x2 the rounds, x14 is the number of a key. */
.globl NAME(values_of)
NAME(values_of):
  TABLE
  mov x0, #0
  mov x13, #0
  cmp x2, #0
  b.le 4f
1:
  and x14, x13, #63
  ldr x14, [x1, x14, lsl #3]
  ldr x14, [x14]
  and x15, x14, #7
  mul x15, x15, x12
  lsr x15, x15, x10
2:
  ldr w16, [x9, x15, lsl #2]
  cbz w16, 3f
  add x17, x8, x16, lsl #4
  ldp x3, x4, [x17]
  ldr x3, [x3]
  add x15, x15, #1
  and x15, x15, x11
  cmp x3, x14
  b.ne 2b
  add x0, x0, x4
3:
  add x13, x13, #1
  cmp x13, x2
  b.ne 1b
4:
  ret
/* An entry is a key and its value. Both columns are added up. */
.globl NAME(sum)
NAME(sum):
  ldr x8, [x0]
  ldr x9, [x0, #16]
  movi v0.2d, #0
  movi v1.2d, #0
  movi v2.2d, #0
  movi v3.2d, #0
  subs x9, x9, #8
  b.lo 2f
1:
  ldp q4, q5, [x8], #32
  ldp q6, q7, [x8], #32
  ldp q16, q17, [x8], #32
  ldp q18, q19, [x8], #32
  add v0.2d, v0.2d, v4.2d
  add v1.2d, v1.2d, v5.2d
  add v2.2d, v2.2d, v6.2d
  add v3.2d, v3.2d, v7.2d
  add v0.2d, v0.2d, v16.2d
  add v1.2d, v1.2d, v17.2d
  add v2.2d, v2.2d, v18.2d
  add v3.2d, v3.2d, v19.2d
  subs x9, x9, #8
  b.hs 1b
2:
  adds x9, x9, #8
  b.eq 4f
3:
  ldr q4, [x8], #16
  add v0.2d, v0.2d, v4.2d
  subs x9, x9, #1
  b.ne 3b
4:
  add v0.2d, v0.2d, v1.2d
  add v2.2d, v2.2d, v3.2d
  add v0.2d, v0.2d, v2.2d
  mov x0, v0.d[1]
  ret
/* The heap is at the end of the frame. x19 are the entries and x20 the slots,
   x21 is the key, x22 the length, x23 the capacity, x24 the mask, x25 the
   shift and x26 the multiplier. */
.globl NAME(grown)
NAME(grown):
  stp x29, x30, [sp, #-96]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  stp x21, x22, [sp, #32]
  stp x23, x24, [sp, #48]
  stp x25, x26, [sp, #64]
  sub x8, x1, x0
  cmp x8, #192
  b.lo Lexhausted
  mov x19, x0
  add x20, x0, #128
  add x0, x0, #192
  stp x0, x1, [sp, #80]
  movi v0.2d, #0
  stp q0, q0, [x20]
  stp q0, q0, [x20, #32]
  mov x21, #0
  mov x22, #0
  mov x23, #8
  mov x24, #15
  mov x25, #60
  MULTIPLIER x26
Linsert:
  mul x9, x21, x26
  lsr x10, x9, x25
1:
  ldr w11, [x20, x10, lsl #2]
  cbz w11, 2f
  sub x11, x11, #1
  add x12, x19, x11, lsl #4
  ldr x13, [x12]
  cmp x13, x21
  b.eq 5f
  add x10, x10, #1
  and x10, x10, x24
  b 1b
2:
  cmp x22, x23
  b.eq Lgrow
3:
  add x12, x19, x22, lsl #4
  stp x21, x21, [x12]
  add x22, x22, #1
  str w22, [x20, x10, lsl #2]
4:
  add x21, x21, #1
  cmp x21, #1000
  b.ne Linsert
  mov x0, x22
  ldp x25, x26, [sp, #64]
  ldp x23, x24, [sp, #48]
  ldp x21, x22, [sp, #32]
  ldp x19, x20, [sp, #16]
  ldp x29, x30, [sp], #96
  ret
5:
  str x21, [x12, #8]
  b 4b
Lexhausted:
  bl NAME(exhausted)
Lgrow:
  add x0, sp, #80
  mov x1, x19
  lsl x2, x23, #4
  bl NAME(widen)
  mov x19, x0
  ldp x20, x9, [sp, #80]
  lsl x23, x23, #1
  sub x9, x9, x20
  lsl x10, x23, #3
  cmp x9, x10
  b.lo Lexhausted
  add x10, x20, x10
  str x10, [sp, #80]
  lsl x24, x23, #1
  sub x24, x24, #1
  sub x25, x25, #1
  movi v0.2d, #0
  mov x9, x20
6:
  stp q0, q0, [x9], #32
  stp q0, q0, [x9], #32
  cmp x9, x10
  b.ne 6b
/* The keys differ, so each takes the next empty slot. */
  mov x9, #0
7:
  add x11, x19, x9, lsl #4
  ldr x11, [x11]
  add x9, x9, #1
  mul x11, x11, x26
  lsr x10, x11, x25
  ldr w12, [x20, x10, lsl #2]
  cbz w12, 9f
8:
  add x10, x10, #1
  and x10, x10, x24
  ldr w12, [x20, x10, lsl #2]
  cbnz w12, 8b
9:
  str w9, [x20, x10, lsl #2]
  cmp x9, x22
  b.ne 7b
  mul x9, x21, x26
  lsr x10, x9, x25
10:
  ldr w11, [x20, x10, lsl #2]
  cbz w11, 3b
  add x10, x10, #1
  and x10, x10, x24
  b 10b
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
/* Of the map at rdi, r8 and r9 are the entries, counted from one, and the
   slots, cl is the shift of a hash and r10 the mask of a slot. */
.macro TABLE
  mov (%rdi), %r8
  mov 8(%rdi), %r9
  mov 24(%rdi), %r10
  mov 32(%rdi), %ecx
  sub $16, %r8
  lea -1(%r10,%r10), %r10
  movabs $0x9e3779b97f4a7c15, %r11
.endm
/* rdx is the round, rdi the key, rbx a slot and rbp the number in it. */
.globl NAME(misses)
NAME(misses):
  push %rbx
  push %rbp
  TABLE
  xor %eax, %eax
  xor %edx, %edx
  test %rsi, %rsi
  jle 5f
.p2align 4
1:
  mov %edx, %edi
  and $511, %edi
  lea 1(%rdi,%rdi), %edi
  mov %rdi, %rbx
  imul %r11, %rbx
  shr %cl, %rbx
  mov (%r9,%rbx,4), %ebp
  test %ebp, %ebp
  jne 3f
2:
  inc %rdx
  cmp %rsi, %rdx
  jne 1b
  jmp 5f
3:
  shl $4, %rbp
  cmp %rdi, (%r8,%rbp)
  je 4f
  inc %rbx
  and %r10, %rbx
  mov (%r9,%rbx,4), %ebp
  test %ebp, %ebp
  jne 3b
  jmp 2b
4:
  inc %rax
  jmp 2b
5:
  pop %rbp
  pop %rbx
  ret
/* rsi are the keys and rdx the rounds left, r12 is the round and rdi the
   number of a key. */
.p2align 4
.globl NAME(values_of)
NAME(values_of):
  push %rbx
  push %rbp
  push %r12
  push %r13
  TABLE
  xor %eax, %eax
  xor %r12d, %r12d
  test %rdx, %rdx
  jle 4f
.p2align 4
1:
  mov %r12d, %edi
  and $63, %edi
  mov (%rsi,%rdi,8), %rdi
  mov (%rdi), %rdi
  mov %edi, %ebx
  and $7, %ebx
  imul %r11, %rbx
  shr %cl, %rbx
2:
  mov (%r9,%rbx,4), %ebp
  test %ebp, %ebp
  je 3f
  shl $4, %rbp
  mov (%r8,%rbp), %r13
  inc %rbx
  and %r10, %rbx
  cmp %rdi, (%r13)
  jne 2b
  add 8(%r8,%rbp), %rax
3:
  inc %r12
  dec %rdx
  jne 1b
4:
  pop %r13
  pop %r12
  pop %rbp
  pop %rbx
  ret
/* An entry is a key and its value. Both columns are added up. */
.p2align 4
.globl NAME(sum)
NAME(sum):
  mov (%rdi), %rsi
  mov 16(%rdi), %rcx
  pxor %xmm0, %xmm0
  pxor %xmm1, %xmm1
  sub $4, %rcx
  jl 2f
.p2align 4
1:
  movdqu (%rsi), %xmm2
  movdqu 16(%rsi), %xmm3
  movdqu 32(%rsi), %xmm4
  movdqu 48(%rsi), %xmm5
  paddq %xmm2, %xmm0
  paddq %xmm3, %xmm1
  paddq %xmm4, %xmm0
  paddq %xmm5, %xmm1
  add $64, %rsi
  sub $4, %rcx
  jge 1b
2:
  add $4, %rcx
  jle 4f
3:
  movdqu (%rsi), %xmm2
  paddq %xmm2, %xmm0
  add $16, %rsi
  dec %rcx
  jne 3b
4:
  paddq %xmm1, %xmm0
  psrldq $8, %xmm0
  movq %xmm0, %rax
  ret
.Lexhausted:
  call exhausted
/* The heap is at the end of the frame. rbx are the entries and rbp the slots,
   r12 is the key, r13 the length, r14 the capacity, r15 the multiplier and cl
   the shift, which 16(%rsp) keeps. */
.p2align 4
.globl NAME(grown)
NAME(grown):
  push %rbx
  push %rbp
  push %r12
  push %r13
  push %r14
  push %r15
  sub $24, %rsp
  mov %rsi, %rax
  sub %rdi, %rax
  cmp $192, %rax
  jb .Lexhausted
  mov %rdi, %rbx
  lea 128(%rdi), %rbp
  lea 192(%rdi), %rax
  mov %rax, (%rsp)
  mov %rsi, 8(%rsp)
  pxor %xmm0, %xmm0
  movups %xmm0, (%rbp)
  movups %xmm0, 16(%rbp)
  movups %xmm0, 32(%rbp)
  movups %xmm0, 48(%rbp)
  xor %r12d, %r12d
  xor %r13d, %r13d
  mov $8, %r14d
  mov $60, %ecx
  movabs $0x9e3779b97f4a7c15, %r15
.p2align 4
.Linsert:
  mov %r12, %rdx
  imul %r15, %rdx
  shr %cl, %rdx
1:
  mov (%rbp,%rdx,4), %eax
  test %eax, %eax
  je 2f
  dec %eax
  shl $4, %rax
  cmp %r12, (%rbx,%rax)
  je 5f
  inc %rdx
  lea -1(%r14,%r14), %rax
  and %rax, %rdx
  jmp 1b
2:
  cmp %r14, %r13
  je .Lgrow
3:
  mov %r13, %rax
  shl $4, %rax
  mov %r12, (%rbx,%rax)
  mov %r12, 8(%rbx,%rax)
  inc %r13
  mov %r13d, (%rbp,%rdx,4)
4:
  inc %r12
  cmp $1000, %r12
  jne .Linsert
  mov %r13, %rax
  add $24, %rsp
  pop %r15
  pop %r14
  pop %r13
  pop %r12
  pop %rbp
  pop %rbx
  ret
5:
  mov %r12, 8(%rbx,%rax)
  jmp 4b
.Lgrow:
  dec %ecx
  mov %ecx, 16(%rsp)
  mov %rsp, %rdi
  mov %rbx, %rsi
  mov %r14, %rdx
  shl $4, %rdx
  call widen
  mov %rax, %rbx
  mov (%rsp), %rbp
  mov 8(%rsp), %rdx
  add %r14, %r14
  sub %rbp, %rdx
  lea (,%r14,8), %rax
  cmp %rax, %rdx
  jb .Lexhausted
  add %rbp, %rax
  mov %rax, (%rsp)
  mov 16(%rsp), %ecx
  pxor %xmm0, %xmm0
  mov %rbp, %rdx
6:
  movups %xmm0, (%rdx)
  movups %xmm0, 16(%rdx)
  movups %xmm0, 32(%rdx)
  movups %xmm0, 48(%rdx)
  add $64, %rdx
  cmp %rax, %rdx
  jne 6b
/* The keys differ, so each takes the next empty slot. */
  lea -1(%r14,%r14), %rdi
  xor %esi, %esi
7:
  mov %rsi, %rax
  shl $4, %rax
  mov (%rbx,%rax), %rdx
  inc %rsi
  imul %r15, %rdx
  shr %cl, %rdx
8:
  cmpl $0, (%rbp,%rdx,4)
  je 9f
  inc %rdx
  and %rdi, %rdx
  jmp 8b
9:
  mov %esi, (%rbp,%rdx,4)
  cmp %r13, %rsi
  jne 7b
  mov %r12, %rdx
  imul %r15, %rdx
  shr %cl, %rdx
10:
  cmpl $0, (%rbp,%rdx,4)
  je 3b
  inc %rdx
  and %rdi, %rdx
  jmp 10b
```
