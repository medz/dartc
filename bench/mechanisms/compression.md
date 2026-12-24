# Compressed streams

[`gzip`](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/io/data_transformer.dart#L152-L154) encodes and
decodes 100 bytes (`small`) or a mebibyte in parts of 64 KiB (`sustained`) at level
6. The format leaves the size of the result to the encoder.

The bytes are lines with a number in each, and the decoded bytes have to be the
same, which both programs find out byte by byte. The answer adds up the decoded lengths.

The C asks zlib with the same level, window and memory for the same parts. Its
output grows by 64 KiB. zlib checks the checksum and the length at the end.

## Native measurements

At [89b45e3a2](https://github.com/medz/dartc/commit/89b45e3a2) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `small 20000` | 270 M | 273 M | 0.99 | 83.5 ms | 458 ms | 0.18 |
| `sustained 10` | 183 M | 166 M | 1.10 | 53.5 ms | 47.0 ms | 1.14 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 7.3 / 5.5 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 51,840 / 1,384 | 53,200 / 1,548 | 58,880 / none |
| File | 98,889 / 34,400 | 78,224 / 71,240 | 81,736 / none |

The Linux C calls the zlib of the system. The image of the emulated x64 system
has no zlib, so its C size is missing.

`sustained` spends the most on finding repetitions, where dartc takes about 5%
more than the zlib of Linux. It reads the parts back in about the time of that
one, but the zlib of macOS needs half. That also has the checksum from
instructions of the processor, and dartc from tables on every target. The parts are
joined at the end, while the C lets zlib write into the result.

### Assembly

No sample of the C is in its own code. zlib has all of `sustained`, and `small`
is zlib, the allocator and clearing its tables. The C calls zlib once or twice
for each 64 KiB, so an assembly control would measure zlib again and there is
none.

## Program and expected output

```dart program.dart
// Arguments: small 20000
// Arguments: sustained 10

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

Uint8List through(Converter<List<int>, List<int>> codec, Uint8List bytes) {
  final to = BytesBuilder(copy: false);
  final sink = codec.startChunkedConversion(
    ByteConversionSink.withCallback(to.add),
  );
  const part = 1 << 16;
  for (var at = 0; at < bytes.length; at += part) {
    final end = at + part;
    sink.add(
      Uint8List.sublistView(bytes, at, end < bytes.length ? end : bytes.length),
    );
  }
  sink.close();
  return to.takeBytes();
}

void main(List<String> args) {
  final rounds = int.parse(args[1]);
  final bytes = Uint8List(args[0] == 'small' ? 100 : 1 << 20);
  var at = 0;
  for (var i = 0; at < bytes.length; i++) {
    for (final unit in 'line ${i * 7919 % 10007} of the text\n'.codeUnits) {
      if (at < bytes.length) bytes[at++] = unit;
    }
  }
  var total = 0;
  for (var round = 0; round < rounds; round++) {
    final decoded = through(gzip.decoder, through(gzip.encoder, bytes));
    var same = decoded.length == bytes.length;
    for (var i = 0; same && i < bytes.length; i++) {
      same = decoded[i] == bytes[i];
    }
    if (same) total += decoded.length;
  }
  print(total);
}
```

```text stdout.small
2000000
```

```text stdout.sustained
10485760
```

## Common native caller

```c caller.c
// Links: -lz
#include "caller.h"
extern int64_t run(const uint8_t *, int64_t, int64_t);
int main(int argc, char **argv) {
  int64_t length = argv[1][1] == 'm' ? 100 : 1 << 20, at = 0;
  Heap heap = reserve();
  uint8_t *bytes = take(&heap, length);
  for (int64_t i = 0; at < length; i++) {
    char line[64];
    int count = sprintf(line, "line %lld of the text\n", (long long)(i * 7919 % 10007));
    for (int k = 0; k < count && at < length; k++) bytes[at++] = line[k];
  }
  printf("%lld\n", (long long)run(bytes, length, input(argv[2])));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <stdlib.h>
#include <zlib.h>
enum { PART = 1 << 16 };
typedef struct Bytes { int64_t length, capacity; uint8_t *bytes; } Bytes;
static void through(int (*step)(z_streamp, int), const uint8_t *bytes,
                    int64_t length, z_stream *stream, Bytes *to) {
  int state = Z_OK;
  for (int64_t at = 0; at < length; at += PART) {
    int64_t count = length - at < PART ? length - at : PART;
    int flush = at + count == length ? Z_FINISH : Z_NO_FLUSH;
    if (step == inflate) flush = Z_NO_FLUSH;
    stream->next_in = (uint8_t *)bytes + at;
    stream->avail_in = count;
    do {
      if (to->capacity - to->length < PART) {
        to->capacity = to->capacity ? 2 * to->capacity : PART;
        to->bytes = realloc(to->bytes, to->capacity);
        if (!to->bytes) exhausted();
      }
      stream->next_out = to->bytes + to->length;
      stream->avail_out = to->capacity - to->length;
      state = step(stream, flush);
      if (state != Z_OK && state != Z_STREAM_END && state != Z_BUF_ERROR)
        outside();
      to->length = to->capacity - stream->avail_out;
    } while (stream->avail_out == 0);
  }
  if (state != Z_STREAM_END) outside();
}
int64_t run(const uint8_t *bytes, int64_t length, int64_t rounds) {
  int64_t total = 0;
  for (int64_t round = 0; round < rounds; round++) {
    z_stream deflating = {0}, inflating = {0};
    Bytes packed = {0}, decoded = {0};
    if (deflateInit2(&deflating, 6, Z_DEFLATED, 31, 8, Z_DEFAULT_STRATEGY))
      exhausted();
    through(deflate, bytes, length, &deflating, &packed);
    deflateEnd(&deflating);
    if (inflateInit2(&inflating, 31)) exhausted();
    through(inflate, packed.bytes, packed.length, &inflating, &decoded);
    inflateEnd(&inflating);
    bool same = decoded.length == length;
    for (int64_t i = 0; same && i < length; i++)
      same = decoded.bytes[i] == bytes[i];
    if (same) total += decoded.length;
    free(packed.bytes);
    free(decoded.bytes);
  }
  return total;
}
```
