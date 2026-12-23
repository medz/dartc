# Views, copies and external bytes

A list of 4,096 bytes is read through [a view from its second byte
on](../../src/sdk/std/lib/typed_data/typed_data.dart#L925-L941) (`view`), as
1,023 big-endian words from there (`words`) and in memory that `malloc` gave
(`external`). `Uint8List.fromList` makes a new list of 64 bytes out of a list of
integers (`collect`), whose first and last are read.

Byte k is 37k + 11 modulo 256. The bytes add up to 522,240, and to 522,229
without the first. Python added up the words with `struct.unpack_from('>I')`.
The integers 64 and 1 at the ends give 65 for each new list.

The C keeps the check of each index. It gives a new list back to `malloc`.

## Program and expected output

```dart program.dart
// Arguments: view 40000
// Arguments: words 100000
// Arguments: external 40000
// Arguments: collect 10000000

import 'dart:ffi';
import 'dart:typed_data';

@Native<Pointer<Uint8> Function(Size)>(symbol: 'malloc')
external Pointer<Uint8> allocate(int bytes);

int sum(Uint8List bytes) {
  var total = 0;
  for (var i = 0; i < bytes.length; i++) {
    total += bytes[i];
  }
  return total;
}

int words(ByteData data) {
  var total = 0;
  for (var at = 0; at + 4 <= data.lengthInBytes; at += 4) {
    total += data.getUint32(at);
  }
  return total;
}

int collect(List<int> values) {
  final bytes = Uint8List.fromList(values);
  return bytes[0] + bytes[bytes.length - 1];
}

void fill(Uint8List bytes) {
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = i * 37 + 11;
  }
}

void main(List<String> args) {
  final kind = args[0], rounds = int.parse(args[1]);
  final all = kind == 'external'
      ? allocate(4096).asTypedList(4096)
      : Uint8List(4096);
  fill(all);
  final view = Uint8List.sublistView(all, 1);
  final data = ByteData.sublistView(view);
  final values = [for (var i = 0; i < 64; i++) 64 - i];
  var total = 0;
  for (var round = 0; round < rounds; round++) {
    total += switch (kind) {
      'view' => sum(view),
      'words' => words(data),
      'external' => sum(all),
      _ => collect(values),
    };
  }
  print(total);
}
```

```text stdout.view
20889160000
```

```text stdout.words
217059007640500000
```

```text stdout.external
20889600000
```

```text stdout.collect
650000000
```

## Common native caller

```c caller.c
#include "caller.h"
typedef struct Bytes { int64_t length; uint8_t *bytes; } Bytes;
extern int64_t run(Bytes, const int64_t *, int64_t, char);
int main(int argc, char **argv) {
  Bytes all = {4096, malloc(4096)};
  int64_t values[64];
  if (!all.bytes) exhausted();
  for (int i = 0; i < 4096; i++) all.bytes[i] = i * 37 + 11;
  for (int i = 0; i < 64; i++) values[i] = 64 - i;
  printf("%lld\n", (long long)run(all, values, input(argv[2]), argv[1][0]));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <stdlib.h>
#include <string.h>
typedef struct Bytes { int64_t length; uint8_t *bytes; } Bytes;
static uint8_t at(const Bytes *list, int64_t index) {
  if ((uint64_t)index >= (uint64_t)list->length) outside();
  return list->bytes[index];
}
static __attribute__((noinline)) int64_t sum(const Bytes *list) {
  int64_t total = 0;
  for (int64_t i = 0; i < list->length; i++) total += at(list, i);
  return total;
}
static __attribute__((noinline)) int64_t words(const Bytes *list) {
  int64_t total = 0;
  for (int64_t at = 0; at + 4 <= list->length; at += 4) {
    uint32_t word;
    memcpy(&word, list->bytes + at, 4);
    total += __builtin_bswap32(word);
  }
  return total;
}
static __attribute__((noinline)) int64_t collect(
    const int64_t *values, int64_t count) {
  Bytes *list = malloc(sizeof(Bytes) + count);
  if (!list) exhausted();
  *list = (Bytes){count, (uint8_t *)(list + 1)};
  for (int64_t i = 0; i < count; i++) list->bytes[i] = values[i];
  int64_t result = at(list, 0) + at(list, count - 1);
  free(list);
  return result;
}
int64_t run(Bytes all, const int64_t *values, int64_t rounds, char kind) {
  Bytes view = {all.length - 1, all.bytes + 1};
  int64_t total = 0;
  for (int64_t round = 0; round < rounds; round++)
    total += kind == 'v' ? sum(&view) : kind == 'w' ? words(&view)
        : kind == 'e' ? sum(&all) : collect(values, 64);
  return total;
}
```
