# Lookup, growth and iteration of a map

[Counting](maps.md) mixes these, and here each is alone. A thousand even
numbers are asked for odd ones (`miss`), which leaves the length 1,000. A
class of the program has eight hashes for 64 keys (`collide`), and every key
is found by an equal one, whose number is its value: 2,016 for all 64. A map
grows from nothing to 1,000 entries in each round (`grow`). The values 0 to 999
of one are added up in [the order of
insertion](../../std/lib/collection/linked_hash_map.dart#L18-L20)
(`iterate`).

The C has [one table](table.h) for all of them, with the hash and the equality
of each type of key compiled in. Iteration looks at the length in each step,
since a change of it is an error. Nothing tells the C compiler that the map
stays the same between two rounds, or it would add up the values once.

## Native measurements

At [afe8340f9](https://github.com/medz/dartc/commit/afe8340f9) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `miss 100000000` | 620 M | 252 M | 2.46 | 167 ms | 97.6 ms | 1.71 |
| `collide 20000000` | 421 M | 209 M | 2.01 | 116 ms | 55.2 ms | 2.10 |
| `grow 20000` | 377 M | 152 M | 2.49 | 106 ms | 37.0 ms | 2.86 |
| `iterate 200000` | 1424 M | 134 M | 10.60 | 402 ms | 50.4 ms | 7.98 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.4 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 22,272 / 3,800 | 23,600 / 3,812 | 24,960 / 3,621 |
| File | 66,057 / 34,176 | 36,752 / 71,120 | 37,656 / 16,456 |

Both compilers of C add up `iterate` with vectors, as its array has no gaps. The
map of dartc asks at each step whether an entry was removed or the map changed,
through a cursor that stays a call so that programs do not grow.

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
int64_t miss(Heap *heap, int64_t n) {
  Table map = new_table(heap);
  for (int64_t i = 0; i < 1000; i++) insert(heap, &map, 2 * i, i, words);
  int64_t found = map.length;
  for (int64_t i = 0; i < n; i++)
    found += lookup(&map, 2 * (i & 511) + 1, words) != NULL;
  return found;
}
int64_t collide(Heap *heap, int64_t n) {
  Table map = new_table(heap);
  Key *keys[64];
  for (int64_t i = 0; i < 64; i++) {
    insert(heap, &map, (int64_t)new_key(heap, i), i, keyed);
    keys[i] = new_key(heap, i);
  }
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++) {
    Entry *entry = lookup(&map, (int64_t)keys[i & 63], keyed);
    if (entry) total += entry->value;
  }
  return total;
}
static int64_t grown(Heap heap) {
  Table map = new_table(&heap);
  for (int64_t i = 0; i < 1000; i++) insert(&heap, &map, i, i, words);
  return map.length;
}
int64_t grow(Heap *heap, int64_t rounds) {
  int64_t total = 0;
  for (int64_t round = 0; round < rounds; round++) total += grown(*heap);
  return total;
}
static __attribute__((noinline)) int64_t sum(const Table *map) {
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
