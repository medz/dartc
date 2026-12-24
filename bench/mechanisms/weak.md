# Weak references and attached data

Objects stay reachable, so [a weak
reference](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/weak.dart#L66-L126) gives its target
(`target`) and [an `Expando`](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/weak.dart#L14-L33) the
number attached to it (`expando`). A new object is attached to [a
finalizer](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/weak.dart#L141-L223) and detached again
(`detach`), and no callback runs. When a collector finds an object dead is
free, so no program waits for that.

A thousand objects have the numbers 0 to 999, which add up to 499,500 in each
round. Each attached object adds one.

An object in the C names its weak reference and has its attached number in [a
table](table.h) by its address. The attachments of a finalizer are in a list
with links both ways, and a table finds one by the token for detaching. Objects
come from `malloc`.

## Native measurements

At [7d76906a7](https://github.com/medz/dartc/commit/7d76906a7) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `target 200000` | 435 M | 297 M | 1.46 | 122 ms | 71 ms | 1.72 |
| `expando 50000` | 851 M | 202 M | 4.21 | 241 ms | 48 ms | 5.02 |
| `detach 10000000` | 1385 M | 1304 M | 1.06 | 388 ms | 162 ms | 2.40 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.5 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 37,824 / 2,084 | 36,816 / 2,352 | 39,200 / 2,357 |
| File | 82,537 / 34,288 | 58,784 / 71,240 | 60,048 / 16,592 |

Both go through the references by an index. dartc also looks at the length of the
list for each, and at an object between the reference and its slot. Both find
what an `Expando` has by a hash table, and dartc by one of weak keys. Three calls
of dartc stay in each access: one for the slot, which calls another twice to tell
objects from numbers, and one for the type of the value.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `target 200000` | 298 M | 210 M | 0.70 | 70.9 ms | 58.3 ms | 0.82 |
| `expando 50000` | 227 M | 151 M | 0.67 | 48.0 ms | 33.9 ms | 0.71 |
| `detach 10000000` | 1330 M | 1342 M | 1.01 | 158 ms | 154 ms | 0.98 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 2,084 / 2,064 | 2,352 / 2,360 | 2,357 / 2,304 |
| File | 34,296 / 34,328 | 71,240 / 71,232 | 16,600 / 16,576 |

The assembly replaces the loops of `target` and `expando`. It reads two
references at once, and has the parts of the table in registers. `detach` is the
allocator, 98% of the time, and both share its C.

## Program and expected output

```dart program.dart
// Arguments: target 200000
// Arguments: expando 50000
// Arguments: detach 10000000

final class Item(final int number);

int targets(List<WeakReference<Item>> references) {
  var total = 0;
  for (final reference in references) {
    total += reference.target?.number ?? 0;
  }
  return total;
}

int attached(Expando<int> numbers, List<Item> items) {
  var total = 0;
  for (final item in items) {
    total += numbers[item] ?? 0;
  }
  return total;
}

int detach(Finalizer<int> finalizer, int number) {
  final item = Item(number);
  finalizer
    ..attach(item, number, detach: item)
    ..detach(item);
  return item.number == number ? 1 : 0;
}

void main(List<String> args) {
  final kind = args[0], rounds = int.parse(args[1]);
  final items = [for (var i = 0; i < 1000; i++) Item(i)];
  final references = [for (final item in items) WeakReference(item)];
  final numbers = Expando<int>();
  for (final item in items) {
    numbers[item] = item.number;
  }
  var total = 0;
  final finalizer = Finalizer<int>((_) => total = -1);
  for (var round = 0; round < rounds; round++) {
    total += switch (kind) {
      'target' => targets(references),
      'expando' => attached(numbers, items),
      _ => detach(finalizer, round),
    };
  }
  print(items.length == 1000 ? total : 0);
}
```

```text stdout.target
99900000000
```

```text stdout.expando
24975000000
```

```text stdout.detach
10000000
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t run(Heap *, int64_t, char);
int main(int argc, char **argv) {
  Heap heap = reserve();
  printf("%lld\n", (long long)run(&heap, input(argv[2]), argv[1][0]));
  return 0;
}
```

## C

```c kernel.c
#include "table.h"
#include <stdlib.h>
typedef struct Weak { struct Item *target; } Weak;
/* The weak reference is cleared when its target is freed. */
typedef struct Item { int64_t number; Weak *weak; } Item;
typedef struct Attachment {
  struct Attachment *before, *after;
  Item *item;
  int64_t token;
} Attachment;
typedef struct Finalizer {
  Attachment all;
  Attachment **slots; /* By the address of what detaches. */
  int64_t count, capacity;
} Finalizer;
static void *allocate(size_t bytes) {
  void *memory = malloc(bytes);
  if (!memory) exhausted();
  return memory;
}
static Item *new_item(int64_t number) {
  Item *item = allocate(sizeof(Item));
  *item = (Item){number, NULL};
  return item;
}
HOT int64_t targets(Weak *const *weak, int64_t n) {
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++)
    total += weak[i]->target ? weak[i]->target->number : 0;
  return total;
}
HOT int64_t attached(
    const Table *numbers, Item *const *items, int64_t n) {
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++) {
    Entry *entry = lookup(numbers, (int64_t)items[i], words);
    if (entry) total += entry->value;
  }
  return total;
}
static int64_t home(const Finalizer *finalizer, const Item *item) {
  return ((uintptr_t)item * 0x9e3779b97f4a7c15) >> 32 & (finalizer->capacity - 1);
}
static void enter(Finalizer *finalizer, Attachment *attachment) {
  int64_t i = home(finalizer, attachment->item);
  while (finalizer->slots[i]) i = (i + 1) & (finalizer->capacity - 1);
  finalizer->slots[i] = attachment;
}
static void attach(Finalizer *finalizer, Item *item, int64_t token) {
  if (2 * (finalizer->count + 1) > finalizer->capacity) {
    free(finalizer->slots);
    finalizer->capacity = finalizer->capacity ? 2 * finalizer->capacity : 8;
    finalizer->slots = calloc(finalizer->capacity, sizeof(Attachment *));
    if (!finalizer->slots) exhausted();
    for (Attachment *a = finalizer->all.after; a != &finalizer->all; a = a->after)
      enter(finalizer, a);
  }
  Attachment *attachment = allocate(sizeof(Attachment));
  *attachment =
      (Attachment){&finalizer->all, finalizer->all.after, item, token};
  finalizer->all.after->before = attachment;
  finalizer->all.after = attachment;
  finalizer->count++;
  enter(finalizer, attachment);
}
static void detach(Finalizer *finalizer, const Item *item) {
  int64_t mask = finalizer->capacity - 1, i = home(finalizer, item);
  while (finalizer->slots[i] && finalizer->slots[i]->item != item)
    i = (i + 1) & mask;
  Attachment *attachment = finalizer->slots[i];
  if (!attachment) return;
  attachment->before->after = attachment->after;
  attachment->after->before = attachment->before;
  free(attachment);
  finalizer->count--;
  /* What follows moves into the gap unless it is nearer to its home. */
  for (int64_t k = (i + 1) & mask; finalizer->slots[k]; k = (k + 1) & mask) {
    if (((k - home(finalizer, finalizer->slots[k]->item)) & mask) <
        ((k - i) & mask))
      continue;
    finalizer->slots[i] = finalizer->slots[k];
    i = k;
  }
  finalizer->slots[i] = NULL;
}
static __attribute__((noinline)) int64_t pass(
    Finalizer *finalizer, int64_t number) {
  Item *item = new_item(number);
  attach(finalizer, item, number);
  detach(finalizer, item);
  int64_t result = item->number == number;
  free(item);
  return result;
}
int64_t run(Heap *heap, int64_t rounds, char kind) {
  Table numbers = new_table(heap);
  Item *items[1000];
  Weak *weak[1000];
  Finalizer finalizer = {0};
  finalizer.all.before = finalizer.all.after = &finalizer.all;
  for (int64_t i = 0; i < 1000; i++) {
    items[i] = new_item(i);
    weak[i] = items[i]->weak = allocate(sizeof(Weak));
    weak[i]->target = items[i];
    insert(heap, &numbers, (int64_t)items[i], i, words);
  }
  int64_t total = 0;
  for (int64_t round = 0; round < rounds; round++)
    total += kind == 't' ? targets(weak, 1000)
        : kind == 'e' ? attached(&numbers, items, 1000) : pass(&finalizer, round);
  for (int64_t i = 0; i < 1000; i++) {
    weak[i]->target = NULL;
    free(weak[i]);
    free(items[i]);
  }
  free(finalizer.slots);
  return total;
}
```

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
.globl NAME(targets)
NAME(targets):
  mov x8, x0
  mov x0, #0
  subs x1, x1, #2
  b.lt 3f
1:
  ldp x9, x10, [x8], #16
  ldr x9, [x9]
  ldr x10, [x10]
  cbz x9, 2f
  ldr x9, [x9]
2:
  add x0, x0, x9
  cbz x10, 2f
  ldr x10, [x10]
2:
  add x0, x0, x10
  subs x1, x1, #2
  b.ge 1b
3:
  tbz x1, #0, 4f
  ldr x9, [x8]
  ldr x9, [x9]
  cbz x9, 4f
  ldr x9, [x9]
  add x0, x0, x9
4:
  ret
/* x8 to x11 are the entries, counted from one, the slots, the shift of a hash
   and the mask of a slot. */
.globl NAME(attached)
NAME(attached):
  ldp x8, x9, [x0]
  ldr x11, [x0, #24]
  ldr w10, [x0, #32]
  sub x8, x8, #16
  lsl x11, x11, #1
  sub x11, x11, #1
  movz x12, #0x7c15
  movk x12, #0x7f4a, lsl #16
  movk x12, #0x79b9, lsl #32
  movk x12, #0x9e37, lsl #48
  mov x0, #0
  cmp x2, #0
  b.le 4f
1:
  ldr x14, [x1], #8
  mul x15, x14, x12
  lsr x15, x15, x10
2:
  ldr w16, [x9, x15, lsl #2]
  cbz w16, 3f
  add x17, x8, x16, lsl #4
  ldp x3, x4, [x17]
  add x15, x15, #1
  and x15, x15, x11
  cmp x3, x14
  b.ne 2b
  add x0, x0, x4
3:
  subs x2, x2, #1
  b.ne 1b
4:
  ret
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
.globl NAME(targets)
NAME(targets):
  xor %eax, %eax
  test %rsi, %rsi
  jle 3f
  lea (%rdi,%rsi,8), %rdi
  neg %rsi
.p2align 4
1:
  mov (%rdi,%rsi,8), %rcx
  mov (%rcx), %rcx
  test %rcx, %rcx
  je 2f
  add (%rcx), %rax
2:
  inc %rsi
  jne 1b
3:
  ret
/* r8 to r10 and cl are the entries, counted from one, the slots, the mask of a
   slot and the shift of a hash. */
.p2align 4
.globl NAME(attached)
NAME(attached):
  push %rbx
  push %rbp
  mov (%rdi), %r8
  mov 8(%rdi), %r9
  mov 24(%rdi), %r10
  mov 32(%rdi), %ecx
  sub $16, %r8
  lea -1(%r10,%r10), %r10
  movabs $0x9e3779b97f4a7c15, %r11
  xor %eax, %eax
  test %rdx, %rdx
  jle 4f
.p2align 4
1:
  mov (%rsi), %rdi
  mov %rdi, %rbx
  imul %r11, %rbx
  shr %cl, %rbx
2:
  mov (%r9,%rbx,4), %ebp
  test %ebp, %ebp
  je 3f
  shl $4, %rbp
  inc %rbx
  and %r10, %rbx
  cmp %rdi, (%r8,%rbp)
  jne 2b
  add 8(%r8,%rbp), %rax
3:
  add $8, %rsi
  dec %rdx
  jne 1b
4:
  pop %rbp
  pop %rbx
  ret
```
