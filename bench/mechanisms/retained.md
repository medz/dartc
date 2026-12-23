# Objects that stay

Every collection reads these again or has to know that it need not. A list
grows to ten million objects and keeps them all (`append`). A queue of a
million objects takes a new one and drops the oldest in each step (`queue`). A
list of 131,072 slots gets a new object in a scattered slot in each step
(`replace`). [Short-lived lists](../lists.md) cover objects that all die at
once.

The keys count the steps from zero. `append` adds up all n of them. `queue`
adds up those that leave, which are the first n − 1,000,000, and `replace` the
first n − 131,072: the multiplier leaves one divided by four and the increment
is odd, so each run of 131,072 steps meets every slot once. The sum of the
first m is m(m − 1) / 2.

The C calls `malloc` and `free` for each object, since they die one by one, and
`realloc` for the list. The assembly would be the same calls. A program without
`free` has to trace what lives, and has to have room for the objects that died
since. The room grows with the root of what lives.

## Native measurements

At [afe8340f9](https://github.com/medz/dartc/commit/afe8340f9) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `append 10000000` | 537 M | 366 M | 1.47 | 139 ms | 156 ms | 0.89 |
| `queue 30000000` | 872 M | 1462 M | 0.60 | 328 ms | 202 ms | 1.63 |
| `replace 20000000` | 289 M | 1068 M | 0.27 | 104 ms | 145 ms | 0.71 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 409.1 / 244.4 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 18,704 / 872 | 20,032 / 1,084 | 21,152 / 1,002 |
| File | 49,641 / 34,000 | 32,656 / 70,984 | 33,544 / 16,416 |

Of the time of `append` more than half is the collector, which copies and frees
what survives. The C gives each block back at a known point.

### Assembly

The allocator takes 91% of the time of `append` in the C on macOS, 95% of
`queue` and 98% of `replace`. The loop of `replace` has nothing to leave out,
and so there is no assembly control:

```text
madd w8, w23, w24, w25       ; the next slot
and  x23, x8, #0x1ffff
ldr  x0, [x20, x23, lsl #3]
cbz  x0, 1f
ldr  x8, [x0]
add  x21, x8, x21
1:
bl   free
mov  w0, #16
bl   malloc
cbz  x0, 2f
stp  x22, xzr, [x0]
str  x0, [x20, x23, lsl #3]
```

## Program and expected output

```dart program.dart
// Arguments: append 10000000
// Arguments: queue 30000000
// Arguments: replace 20000000

final class Item(final int key) {
  Item? next;
}

int append(int n) {
  final list = <Item>[];
  for (var i = 0; i < n; i++) {
    list.add(Item(i));
  }
  var sum = 0;
  for (final item in list) {
    sum += item.key;
  }
  return sum;
}

int queue(int n) {
  var head = Item(0), tail = head, sum = 0;
  for (var i = 1; i < n; i++) {
    final item = Item(i);
    tail.next = item;
    tail = item;
    if (i >= 1000000) {
      sum += head.key;
      head = head.next!;
    }
  }
  return sum;
}

int replace(int n) {
  final list = List<Item?>.filled(131072, null);
  var at = 0, sum = 0;
  for (var i = 0; i < n; i++) {
    at = (at * 1229 + 1) & 131071;
    sum += list[at]?.key ?? 0;
    list[at] = Item(i);
  }
  return sum;
}

void main(List<String> args) {
  final n = int.parse(args[1]);
  print(switch (args[0]) {
    'append' => append(n),
    'queue' => queue(n),
    _ => replace(n),
  });
}
```

```text stdout.append
49999995000000
```

```text stdout.queue
420499985500000
```

```text stdout.replace
197387140000128
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t append(int64_t), queue(int64_t), replace(int64_t);
int main(int argc, char **argv) {
  int64_t n = input(argv[2]);
  int64_t (*run)(int64_t) = argv[1][0] == 'a' ? append
      : argv[1][0] == 'q' ? queue : replace;
  printf("%lld\n", (long long)run(n));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <stdlib.h>
typedef struct Item Item;
struct Item { int64_t key; Item *next; };
static Item *create(int64_t key) {
  Item *item = malloc(sizeof(Item));
  if (!item) exhausted();
  *item = (Item){key, NULL};
  return item;
}
int64_t append(int64_t n) {
  int64_t capacity = 0, sum = 0;
  Item **list = NULL;
  for (int64_t i = 0; i < n; i++) {
    if (i == capacity) {
      capacity = 2 * capacity + 2;
      list = realloc(list, capacity * sizeof(Item *));
      if (!list) exhausted();
    }
    list[i] = create(i);
  }
  for (int64_t i = 0; i < n; i++) sum += list[i]->key;
  return sum;
}
int64_t queue(int64_t n) {
  Item *head = create(0), *tail = head;
  int64_t sum = 0;
  for (int64_t i = 1; i < n; i++) {
    tail = tail->next = create(i);
    if (i < 1000000) continue;
    Item *old = head;
    sum += old->key;
    head = old->next;
    free(old);
  }
  return sum;
}
int64_t replace(int64_t n) {
  Item **list = calloc(131072, sizeof(Item *));
  if (!list) exhausted();
  int64_t at = 0, sum = 0;
  for (int64_t i = 0; i < n; i++) {
    at = (at * 1229 + 1) & 131071;
    Item *old = list[at];
    if (old) sum += old->key;
    free(old);
    list[at] = create(i);
  }
  return sum;
}
```

## Measurements

At [11ccff41](https://github.com/medz/dartc/commit/11ccff41), on an Apple M3 Max.
Linux ran in a virtual machine there, with glibc 2.36. A cell has the processor
time in milliseconds and the peak memory in megabytes. macOS shows the median of
11 runs and Linux the least time of 7.

| | macOS ARM64 | C | Linux ARM64 | C |
| --- | ---: | ---: | ---: | ---: |
| `append` | 145, 390 | 105, 233 | 153, 345 | 168, 383 |
| `queue` | 245, 36 | 416, 17 | 358, 39 | 212, 32 |
| `replace` | 85, 14 | 306, 5 | 104, 20 | 154, 9 |

An object has a header of eight bytes for its class and its marks, so an `Item`
takes 24 bytes. `malloc` takes 16 for it on macOS and 32 with glibc.

- `append` is behind C on macOS. Each full trace reads all that lives, and
  there are as many as doublings. Darwin gives a page to memory that is only
  read, so the free half of the list counts too. On Linux it does not.
- `queue` is behind C on Linux. No object dies young, so each of its
  collections is a full trace, which reads a million objects to make room for
  about 420,000. More room would cost memory instead.
- `replace` keeps room for the objects that died, where `free` gives each back
  at once.

Linux x64 was not measured, since no such machine was at hand.
