# UTF-8 in whole and in parts

[A decoder](../../std/lib/convert/utf.dart#L45-L57) makes a String of
about 4,000 bytes that are ASCII (`ascii`), of one to four bytes for a character
(`mixed`) or have a wrong byte in every line, for which it writes U+FFFD
(`malformed`). It gets the mixed bytes in parts of seven too, which split
characters (`chunked`), and encodes the mixed text (`encode`). `ascii.decode`
(`plain`) refuses other bytes.

A line of the ASCII text has 45 characters, and there are 90. The mixed line has
24 UTF-16 units in 40 bytes and occurs 115 times, and one wrong byte adds a
unit to each of 90 ASCII lines. The answers are the lengths times the rounds.

The C keeps a text with units below 256 in bytes and any other in 16-bit units,
like dartc. It looks for the first byte beyond ASCII in words, counts the units,
allocates and then writes. Texts come from `malloc`. The parts are written to a
buffer that doubles.

## Native measurements

At [afe8340f9](https://github.com/medz/dartc/commit/afe8340f9) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `ascii 200000` | 175 M | 197 M | 0.89 | 49.9 ms | 48.7 ms | 1.02 |
| `plain 200000` | 172 M | 195 M | 0.89 | 49.6 ms | 48.7 ms | 1.02 |
| `mixed 50000` | 1579 M | 2201 M | 0.72 | 434 ms | 639 ms | 0.68 |
| `malformed 50000` | 1552 M | 1402 M | 1.11 | 428 ms | 623 ms | 0.69 |
| `chunked 20000` | 2281 M | 774 M | 2.95 | 594 ms | 235 ms | 2.53 |
| `encode 50000` | 759 M | 359 M | 2.12 | 212 ms | 376 ms | 0.57 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.3 / 1.7 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 29,016 / 3,124 | 30,352 / 5,060 | 31,776 / 5,014 |
| File | 66,057 / 34,272 | 44,944 / 71,592 | 45,624 / 20,824 |

Whole texts are at the level of the C or ahead. A chunked conversion makes a text
for every piece of seven bytes and appends it to a buffer.

## Program and expected output

```dart program.dart
// Arguments: ascii 200000
// Arguments: plain 200000
// Arguments: mixed 50000
// Arguments: malformed 50000
// Arguments: chunked 20000
// Arguments: encode 50000

import 'dart:convert';
import 'dart:typed_data';

int chunked(Uint8List bytes) {
  final to = StringBuffer();
  final sink = utf8.decoder.startChunkedConversion(
    StringConversionSink.fromStringSink(to),
  );
  for (var at = 0; at < bytes.length; at += 7) {
    final end = at + 7;
    sink.add(
      Uint8List.sublistView(bytes, at, end < bytes.length ? end : bytes.length),
    );
  }
  sink.close();
  return to.toString().length;
}

void main(List<String> args) {
  final kind = args[0], rounds = int.parse(args[1]);
  const line = 'The quick brown fox jumps over the lazy dog.\n';
  const mixed = '\u017ba\u017c\u00f3\u0142\u0107 g\u0119\u015bl\u0105 ja\u017a\u0144 \u6f22\u5b57 \u{1f600}\n';
  final text = kind == 'mixed' || kind == 'chunked' || kind == 'encode'
      ? mixed * 115
      : line * 90;
  final bytes = kind == 'malformed'
      ? Uint8List.fromList([
          for (var i = 0; i < 90; i++) ...[...line.codeUnits, 0xff],
        ])
      : utf8.encode(text);
  var total = 0;
  for (var round = 0; round < rounds; round++) {
    total += switch (kind) {
      'malformed' => utf8.decode(bytes, allowMalformed: true).length,
      'chunked' => chunked(bytes),
      'encode' => utf8.encode(text).length,
      'plain' => ascii.decode(bytes).length,
      _ => utf8.decode(bytes).length,
    };
  }
  print(total);
}
```

```text stdout.ascii
810000000
```

```text stdout.plain
810000000
```

```text stdout.mixed
138000000
```

```text stdout.malformed
207000000
```

```text stdout.chunked
55200000
```

```text stdout.encode
230000000
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t run(const uint8_t *, int64_t, const uint16_t *, int64_t, int64_t,
                   const char *);
int main(int argc, char **argv) {
  static const char line[] = "The quick brown fox jumps over the lazy dog.\n";
  static const char mixed[] = "\u017ba\u017c\u00f3\u0142\u0107 g\u0119\u015bl\u0105 "
      "ja\u017a\u0144 \u6f22\u5b57 \U0001f600\n";
  static const uint16_t units[] = u"\u017ba\u017c\u00f3\u0142\u0107 g\u0119\u015bl\u0105 "
      u"ja\u017a\u0144 \u6f22\u5b57 \U0001f600\n";
  const char *kind = argv[1];
  bool many = strcmp(kind, "mixed") == 0 || strcmp(kind, "chunked") == 0 ||
      strcmp(kind, "encode") == 0;
  int64_t count = many ? sizeof(mixed) - 1 : sizeof(line) - 1;
  int64_t wide = sizeof(units) / 2 - 1, length = 0;
  static uint8_t bytes[8192];
  static uint16_t text[8192];
  for (int i = 0; i < (many ? 115 : 90); i++) {
    memcpy(bytes + length, many ? mixed : line, count);
    length += count;
    if (strcmp(kind, "malformed") == 0) bytes[length++] = 0xff;
    memcpy(text + i * wide, units, wide * 2);
  }
  long long total = run(bytes, length, text, 115 * wide, input(argv[2]), kind);
  printf("%lld\n", total);
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <stdlib.h>
#include <string.h>
typedef struct Text { int64_t length; bool wide; uint8_t bytes[]; } Text;
static void *allocate(size_t bytes) {
  void *memory = malloc(bytes);
  if (!memory) exhausted();
  return memory;
}
static Text *new_text(int64_t length, bool wide) {
  Text *text = allocate(sizeof(Text) + (length << wide));
  text->length = length;
  text->wide = wide;
  return text;
}
static int64_t ascii_end(const uint8_t *bytes, int64_t length) {
  int64_t i = 0;
  for (; i + 8 <= length; i += 8) {
    uint64_t word;
    memcpy(&word, bytes + i, 8);
    if (word & 0x8080808080808080) break;
  }
  while (i < length && bytes[i] < 0x80) i++;
  return i;
}
/* The character at the start of `bytes` and its length in `*size`, which is
   less than zero for one that goes on after the end. A wrong one gives U+FFFD
   for the bytes that could begin a character. */
static int32_t character(const uint8_t *bytes, int64_t length, int *size) {
  uint8_t first = bytes[0];
  *size = 1;
  if (first < 0x80) return first;
  int count = first < 0xc2 ? 0 : first < 0xe0 ? 2 : first < 0xf0 ? 3
      : first < 0xf5 ? 4 : 0;
  if (count == 0) return -1;
  int32_t value = first & (0x7f >> count);
  for (int i = 1; i < count; i++) {
    if (i == length) {
      *size = -i;
      return -1;
    }
    uint8_t low = i > 1 ? 0x80 : first == 0xe0 ? 0xa0 : first == 0xf0 ? 0x90 : 0x80;
    uint8_t high = i > 1 ? 0xbf : first == 0xed ? 0x9f : first == 0xf4 ? 0x8f : 0xbf;
    if (bytes[i] < low || bytes[i] > high) {
      *size = i;
      return -1;
    }
    value = value << 6 | (bytes[i] & 0x3f);
  }
  *size = count;
  return value;
}
static int64_t put(uint16_t *to, int64_t at, int32_t value) {
  if (value < 0x10000) {
    to[at] = value;
    return at + 1;
  }
  to[at] = 0xd7c0 + (value >> 10);
  to[at + 1] = 0xdc00 + (value & 0x3ff);
  return at + 2;
}
/* Writes the units of `bytes`, or only counts them without `to`. A character
   that goes on after the end is left in `*rest` if there is one. */
static int64_t units(const uint8_t *bytes, int64_t length, bool lenient,
                     uint16_t *to, int64_t *rest, int32_t *highest) {
  int64_t count = 0;
  for (int64_t i = 0; i < length;) {
    int size;
    int32_t value = character(bytes + i, length - i, &size);
    if (size < 0 && rest) {
      *rest = -size;
      break;
    }
    if (value < 0) {
      if (!lenient) outside();
      value = 0xfffd;
    }
    if (highest && value > *highest) *highest = value;
    if (to) count = put(to, count, value);
    else count += value < 0x10000 ? 1 : 2;
    i += size < 0 ? -size : size;
  }
  return count;
}
static __attribute__((noinline)) Text *decode(
    const uint8_t *bytes, int64_t length, bool lenient) {
  int64_t plain = ascii_end(bytes, length);
  if (plain == length) {
    Text *text = new_text(length, false);
    memcpy(text->bytes, bytes, length);
    return text;
  }
  int32_t highest = 0;
  const uint8_t *more = bytes + plain;
  int64_t count = units(more, length - plain, lenient, NULL, NULL, &highest);
  Text *text = new_text(plain + count, true);
  uint16_t *to = (uint16_t *)text->bytes;
  for (int64_t i = 0; i < plain; i++) to[i] = bytes[i];
  units(more, length - plain, lenient, to + plain, NULL, NULL);
  if (highest < 256) {
    Text *narrow = new_text(text->length, false);
    for (int64_t i = 0; i < text->length; i++) narrow->bytes[i] = to[i];
    free(text);
    return narrow;
  }
  return text;
}
static __attribute__((noinline)) Text *decode_ascii(
    const uint8_t *bytes, int64_t length) {
  if (ascii_end(bytes, length) != length) outside();
  Text *text = new_text(length, false);
  memcpy(text->bytes, bytes, length);
  return text;
}
typedef struct Decoder {
  uint8_t kept[4];
  int64_t kept_count, length, capacity;
  uint16_t *units;
} Decoder;
static __attribute__((noinline)) void add(
    Decoder *to, const uint8_t *bytes, int64_t length) {
  while (to->capacity < to->length + length + 4) {
    to->capacity = to->capacity ? 2 * to->capacity : 64;
    to->units = realloc(to->units, to->capacity * 2);
    if (!to->units) exhausted();
  }
  while (to->kept_count > 0 && length > 0) {
    int size;
    to->kept[to->kept_count++] = *bytes++;
    length--;
    int32_t value = character(to->kept, to->kept_count, &size);
    if (size < 0) continue;
    if (value < 0) outside();
    to->length = put(to->units, to->length, value);
    to->kept_count = 0;
  }
  int64_t rest = 0;
  to->length += units(bytes, length, false, to->units + to->length, &rest, NULL);
  if (rest > 0) {
    memcpy(to->kept, bytes + length - rest, rest);
    to->kept_count = rest;
  }
}
static int64_t chunked(const uint8_t *bytes, int64_t length) {
  Decoder to = {0};
  for (int64_t at = 0; at < length; at += 7)
    add(&to, bytes + at, length - at < 7 ? length - at : 7);
  if (to.kept_count > 0) outside();
  Text *text = new_text(to.length, true);
  memcpy(text->bytes, to.units, to.length * 2);
  free(to.units);
  int64_t count = text->length;
  free(text);
  return count;
}
static int64_t encode_to(uint8_t *to, const uint16_t *text, int64_t length) {
  int64_t count = 0;
  for (int64_t i = 0; i < length; i++) {
    int32_t value = text[i];
    if (value >> 10 == 0x36 && i + 1 < length && text[i + 1] >> 10 == 0x37)
      value = ((value & 0x3ff) << 10) + (text[++i] & 0x3ff) + 0x10000;
    else if (value >> 11 == 0x1b) value = 0xfffd;
    int more = value < 0x80 ? 0 : value < 0x800 ? 1 : value < 0x10000 ? 2 : 3;
    if (to) {
      static const uint8_t leads[] = {0, 0xc0, 0xe0, 0xf0};
      to[count] = leads[more] | value >> 6 * more;
      for (int k = 1; k <= more; k++)
        to[count + k] = 0x80 | (value >> 6 * (more - k) & 0x3f);
    }
    count += more + 1;
  }
  return count;
}
static __attribute__((noinline)) int64_t encode(
    const uint16_t *text, int64_t length) {
  int64_t count = encode_to(NULL, text, length);
  Text *bytes = new_text(count, false);
  encode_to(bytes->bytes, text, length);
  free(bytes);
  return count;
}
static int64_t taken(Text *text) {
  int64_t length = text->length;
  free(text);
  return length;
}
int64_t run(const uint8_t *bytes, int64_t length, const uint16_t *text,
            int64_t text_length, int64_t rounds, const char *kind) {
  int64_t total = 0;
  for (int64_t round = 0; round < rounds; round++) {
    switch (kind[0]) {
      case 'c': total += chunked(bytes, length); break;
      case 'e': total += encode(text, text_length); break;
      case 'p': total += taken(decode_ascii(bytes, length)); break;
      default: total += taken(decode(bytes, length, kind[1] == 'a')); break;
    }
  }
  return total;
}
```
