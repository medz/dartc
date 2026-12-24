# Collection literals

A round makes one literal, puts it in one of 16 places and reads the one that
was there. [The elements are evaluated in order](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L10177-L10200).

A list of three numbers (`fixed`) holds i, i + 1 and i + 2, and the second is
read. A list with [a spread](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L10020) of eight numbers between
two others (`spread`) is read at its end, where i is. A map in which
[a key occurs twice](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/collection/linked_hash_map.dart#L18-L20)
(`keys`) has the length two and the later value two. All but the last 16 of n
literals are read, so the sums are those of i + 1 and of i below n - 16, and
four for each of them.

What a new literal replaces is dead. The C gives it back to `malloc`. Its map
has room for the entries of the literal and compares the keys one by one.

## Native measurements

At [d61a34454](https://github.com/medz/dartc/commit/d61a34454) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `fixed 20000000` | 209 M | 1030 M | 0.20 | 57 ms | 133 ms | 0.43 |
| `spread 20000000` | 405 M | 1215 M | 0.33 | 107 ms | 148 ms | 0.72 |
| `keys 20000000` | 1678 M | 1087 M | 1.54 | 427 ms | 145 ms | 2.95 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 1.9 / 1.2 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 21,828 / 1,964 | 23,184 / 1,500 | 25,024 / 1,405 |
| File | 66,057 / 34,144 | 37,264 / 71,024 | 38,712 / 16,400 |

A fixed literal is one allocation. A literal with a spread begins with room for
its own elements and for those of a list that it spreads, and takes them by their
index. A map is four allocations and computes a hash for each key, where the C
makes one and compares the keys one by one. A map that did so for up to eight
keys took 1437 M cycles here, but twice the time of its cells to find one of
eight strings or objects, so all maps with keys have cells.

### Assembly

The allocator takes 90% of the time of the C on macOS, and copying the spread
4%. Its own code has 7%, 8% and 6%. That of `fixed` is what an author would
write between the calls, and so there is no assembly control:

```text
str  x25, [x21, #8]          ; i, after free
add  x8, x25, #2
add  x25, x25, #1
stp  x25, x8, [x21, #16]     ; i + 1 and i + 2
str  x21, [x23, x26, lsl #3] ; the place
cmp  x25, x20
b.eq 2f
and  x26, x25, #15
ldr  x22, [x23, x26, lsl #3] ; the old list
mov  w0, #32
bl   malloc
```

## Program and expected output

```dart program.dart
// Arguments: fixed 20000000
// Arguments: spread 20000000
// Arguments: keys 20000000

int fixed(int n) {
  final kept = List.filled(16, const [0, 0, 0]);
  var total = 0;
  for (var i = 0; i < n; i++) {
    total += kept[i & 15][1];
    kept[i & 15] = [i, i + 1, i + 2];
  }
  return total;
}

int spread(int n, List<int> values) {
  final kept = List.filled(16, List.filled(10, 0));
  var total = 0;
  for (var i = 0; i < n; i++) {
    final old = kept[i & 15];
    total += old[old.length - 1];
    kept[i & 15] = [i, ...values, i];
  }
  return total;
}

int keys(int n) {
  final kept = List.filled(16, <int, int>{});
  var total = 0;
  for (var i = 0; i < n; i++) {
    final old = kept[i & 15];
    total += old.length + (old[i & 7] ?? 0);
    kept[i & 15] = {i & 7: i, 8: 1, i & 7: 2};
  }
  return total;
}

void main(List<String> args) {
  final n = int.parse(args[1]);
  print(switch (args[0]) {
    'fixed' => fixed(n),
    'spread' => spread(n, [for (var i = 0; i < 8; i++) i]),
    _ => keys(n),
  });
}
```

```text stdout.fixed
199999690000120
```

```text stdout.spread
199999670000136
```

```text stdout.keys
79999936
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t run_fixed(int64_t), run_keys(int64_t);
extern int64_t run_spread(int64_t, const int64_t *, int64_t);
int main(int argc, char **argv) {
  int64_t n = input(argv[2]), values[8];
  for (int i = 0; i < 8; i++) values[i] = i;
  printf("%lld\n", (long long)(
      argv[1][0] == 'f' ? run_fixed(n)
      : argv[1][0] == 's' ? run_spread(n, values, 8) : run_keys(n)));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <stdlib.h>
#include <string.h>
typedef struct List { int64_t length; int64_t values[]; } List;
typedef struct Entry { int64_t key, value; } Entry;
typedef struct Map { int64_t length; Entry entries[]; } Map;
static void *allocate(size_t bytes) {
  void *memory = malloc(bytes);
  if (!memory) exhausted();
  return memory;
}
static List *list(int64_t length) {
  List *list = allocate(sizeof(List) + length * sizeof(int64_t));
  list->length = length;
  return list;
}
static int64_t at(const List *list, int64_t index) {
  if ((uint64_t)index >= (uint64_t)list->length) outside();
  return list->values[index];
}
int64_t run_fixed(int64_t n) {
  List *kept[16] = {0};
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++) {
    List *old = kept[i & 15], *made = list(3);
    if (old) total += at(old, 1);
    free(old);
    made->values[0] = i;
    made->values[1] = i + 1;
    made->values[2] = i + 2;
    kept[i & 15] = made;
  }
  for (int i = 0; i < 16; i++) free(kept[i]);
  return total;
}
int64_t run_spread(int64_t n, const int64_t *values, int64_t count) {
  List *kept[16] = {0};
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++) {
    List *old = kept[i & 15], *made = list(count + 2);
    if (old) total += at(old, old->length - 1);
    free(old);
    made->values[0] = i;
    memcpy(made->values + 1, values, count * sizeof(int64_t));
    made->values[count + 1] = i;
    kept[i & 15] = made;
  }
  for (int i = 0; i < 16; i++) free(kept[i]);
  return total;
}
static Entry *find(Map *map, int64_t key) {
  for (int64_t i = 0; i < map->length; i++)
    if (map->entries[i].key == key) return &map->entries[i];
  return NULL;
}
static void put(Map *map, int64_t key, int64_t value) {
  Entry *entry = find(map, key);
  if (entry) entry->value = value;
  else map->entries[map->length++] = (Entry){key, value};
}
int64_t run_keys(int64_t n) {
  Map *kept[16] = {0};
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++) {
    Map *old = kept[i & 15], *made = allocate(sizeof(Map) + 3 * sizeof(Entry));
    if (old) {
      Entry *entry = find(old, i & 7);
      total += old->length + (entry ? entry->value : 0);
    }
    free(old);
    made->length = 0;
    put(made, i & 7, i);
    put(made, 8, 1);
    put(made, i & 7, 2);
    kept[i & 15] = made;
  }
  for (int i = 0; i < 16; i++) free(kept[i]);
  return total;
}
```
