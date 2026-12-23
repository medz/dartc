# Copies between typed lists

[`setRange`](../../std/lib/core/list.dart#L791-L817) copies 1 to 64 bytes
or a mebibyte from one `Uint8List` to another, each time from and to another
offset below 64, and the last byte is read back. In one more program both are
the same list (`overlap`), and the ranges of 64 bytes are eight apart.

Byte k of the source is k modulo 256. The last one of a copy of s bytes is
offset + s - 1 for up to 64, which sums to 2,016 + 64(s - 1) over all
offsets. A mebibyte gives the offset less one, or 255, which sums to 2,208. All
bytes of the one list are 7.

The C checks both ranges and calls `memmove`. Its lists also have an offset and
can be read-only, as any `Uint8List` can be a view.

## Program and expected output

```dart program.dart
// Arguments: 1 64000000
// Arguments: 7 64000000
// Arguments: 8 64000000
// Arguments: 16 64000000
// Arguments: 32 64000000
// Arguments: 64 64000000
// Arguments: 1048576 6400
// Arguments: overlap 64000000

import 'dart:typed_data';

int copy(Uint8List to, Uint8List from, int size, int shift, int n) {
  var total = 0;
  for (var i = 0; i < n; i++) {
    final start = i * 5 & 63, at = shift + (shift == 0 ? i & 63 : start);
    to.setRange(at, at + size, from, start);
    total += to[at + size - 1];
  }
  return total;
}

void main(List<String> args) {
  final n = int.parse(args[1]);
  if (args[0] == 'overlap') {
    final bytes = Uint8List(256)..fillRange(0, 256, 7);
    print(copy(bytes, bytes, 64, 8, n));
    return;
  }
  final size = int.parse(args[0]);
  final from = Uint8List(size + 64);
  for (var i = 0; i < from.length; i++) {
    from[i] = i;
  }
  print(copy(Uint8List(size + 64), from, size, 0, n));
}
```

```text stdout.1
2016000000
```

```text stdout.7
2400000000
```

```text stdout.8
2464000000
```

```text stdout.16
2976000000
```

```text stdout.32
4000000000
```

```text stdout.64
6048000000
```

```text stdout.1048576
220800
```

```text stdout.overlap
448000000
```

## Common native caller

```c caller.c
#include "caller.h"
typedef struct Bytes {
  int64_t length, writable, offset;
  uint8_t *bytes;
} Bytes;
extern int64_t copy(const Bytes *, const Bytes *, int64_t, int64_t, int64_t);
static Bytes bytes(Heap *heap, int64_t length) {
  Bytes list = {length, length, 0, take(heap, length)};
  memset(list.bytes, 0, length);
  return list;
}
int main(int argc, char **argv) {
  Heap heap = reserve();
  int64_t n = input(argv[2]), total;
  if (argv[1][0] == 'o') {
    Bytes list = bytes(&heap, 256);
    memset(list.bytes, 7, 256);
    total = copy(&list, &list, 64, 8, n);
  } else {
    int64_t size = input(argv[1]);
    Bytes from = bytes(&heap, size + 64), to = bytes(&heap, size + 64);
    for (int64_t i = 0; i < from.length; i++) from.bytes[i] = i;
    total = copy(&to, &from, size, 0, n);
  }
  printf("%lld\n", (long long)total);
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <string.h>
typedef struct Bytes {
  int64_t length, writable, offset;
  uint8_t *bytes;
} Bytes;
static void set_range(const Bytes *to, int64_t start, int64_t end,
                      const Bytes *from, int64_t skip) {
  if (to->writable < 0) outside();
  if (start < 0 || end < start || end > to->length) outside();
  if (skip < 0 || end - start > from->length - skip) outside();
  memmove(to->bytes + to->offset + start, from->bytes + from->offset + skip,
          end - start);
}
int64_t copy(const Bytes *to, const Bytes *from, int64_t size, int64_t shift,
             int64_t n) {
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++) {
    int64_t start = i * 5 & 63, at = shift + (shift == 0 ? i & 63 : start);
    set_range(to, at, at + size, from, start);
    int64_t last = at + size - 1;
    if ((uint64_t)last >= (uint64_t)to->length) outside();
    total += to->bytes[to->offset + last];
  }
  return total;
}
```
