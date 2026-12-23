# Weak references and attached data

Objects stay reachable, so [a weak
reference](../../std/lib/core/weak.dart#L66-L126) gives its target
(`target`) and [an `Expando`](../../std/lib/core/weak.dart#L14-L33) the
number attached to it (`expando`). A new object is attached to [a
finalizer](../../std/lib/core/weak.dart#L141-L223) and detached again
(`detach`), and no callback runs. When a collector finds an object dead is
free, so no program waits for that.

A thousand objects have the numbers 0 to 999, which add up to 499,500 in each
round. Each attached object adds one.

An object in the C names its weak reference and has its attached number in [a
table](table.h) by its address. The attachments of a finalizer are in a list
with links both ways, and a table finds one by the token for detaching. Objects
come from `malloc`.

## Native measurements

At [afe8340f9](https://github.com/medz/dartc/commit/afe8340f9) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `target 200000` | 1452 M | 296 M | 4.91 | 433 ms | 69.4 ms | 6.24 |
| `expando 50000` | 1154 M | 213 M | 5.42 | 309 ms | 46.7 ms | 6.62 |
| `detach 10000000` | 1421 M | 1297 M | 1.10 | 377 ms | 147 ms | 2.56 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.5 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 35,216 / 2,084 | 33,632 / 2,352 | 35,328 / 2,357 |
| File | 82,537 / 34,288 | 55,968 / 71,240 | 56,592 / 16,592 |

A list of weak references goes through an iterator that stays a call. The C reads
an array. Both find what an `Expando` has by a hash table, and dartc by one of
weak keys.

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
static __attribute__((noinline)) int64_t targets(Weak *const *weak, int64_t n) {
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++)
    total += weak[i]->target ? weak[i]->target->number : 0;
  return total;
}
static __attribute__((noinline)) int64_t attached(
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
