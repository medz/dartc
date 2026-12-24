# UTF-8 in whole and in parts

[A decoder](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/convert/utf.dart#L45-L57) makes a String of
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

At [8e4a5d6ec](https://github.com/medz/dartc/commit/8e4a5d6ec) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `ascii 200000` | 125 M | 188 M | 0.66 | 36.1 ms | 42.7 ms | 0.85 |
| `plain 200000` | 122 M | 193 M | 0.63 | 35.6 ms | 42.5 ms | 0.84 |
| `mixed 50000` | 730 M | 2286 M | 0.32 | 204 ms | 687 ms | 0.30 |
| `malformed 50000` | 400 M | 1381 M | 0.29 | 112 ms | 807 ms | 0.14 |
| `chunked 20000` | 1019 M | 786 M | 1.30 | 286 ms | 236 ms | 1.21 |
| `encode 50000` | 756 M | 1053 M | 0.72 | 207 ms | 371 ms | 0.56 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.0 / 1.7 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 28,588 / 3,496 | 29,936 / 5,276 | 31,728 / 5,166 |
| File | 66,054 / 34,352 | 44,432 / 71,704 | 45,504 / 20,896 |

Whole texts are ahead of the C. dartc counts the units by words and looks at each
character only when it writes it, which the C does twice.

A chunked conversion to a `StringBuffer` decodes each piece in the block of the
buffer. For a piece of seven bytes, 78 cycles against 60 remain. The C puts the
state, the character and the buffer in one function. In dartc the piece goes
through `add`, `write` and the decoder, and a split character is a piece of its
own. Any other sink gets a String for each piece.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `ascii 200000` | 199 M | 108 M | 0.54 | 42.6 ms | 16.8 ms | 0.39 |
| `plain 200000` | 200 M | 104 M | 0.52 | 43.0 ms | 17.1 ms | 0.40 |
| `mixed 50000` | 2317 M | 1105 M | 0.48 | 711 ms | 306 ms | 0.43 |
| `malformed 50000` | 1414 M | 370 M | 0.26 | 808 ms | 99.2 ms | 0.12 |
| `chunked 20000` | 784 M | 589 M | 0.75 | 237 ms | 160 ms | 0.68 |
| `encode 50000` | 1064 M | 470 M | 0.44 | 393 ms | 128 ms | 0.33 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 3,496 / 3,792 | 5,276 / 5,020 | 5,166 / 5,246 |
| File | 34,344 / 34,360 | 71,712 / 71,768 | 20,904 / 20,816 |

The assembly replaces the search for ASCII, the decoder and the encoder. It
looks at 64 bytes at once, tells the length of a character by its first byte and
checks its bits together at the end. The C asks for each byte that goes on
whether it is one.

The C of both tables was measured again when the assembly was written.

Its `encode` freed the bytes at once before, so the compiler left out the pass that
writes them.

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
typedef struct Text { int64_t length; bool wide; _Alignas(8) uint8_t bytes[]; } Text;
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
HOT int64_t ascii_end(const uint8_t *bytes, int64_t length) {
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
HOT int64_t units(const uint8_t *bytes, int64_t length, bool lenient,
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
HOT Text *encode(
    const uint16_t *text, int64_t length) {
  int64_t count = encode_to(NULL, text, length);
  Text *bytes = new_text(count, false);
  encode_to(bytes->bytes, text, length);
  return bytes;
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
      case 'e': total += taken(encode(text, text_length)); break;
      case 'p': total += taken(decode_ascii(bytes, length)); break;
      default: total += taken(decode(bytes, length, kind[1] == 'a')); break;
    }
  }
  return total;
}
```

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
/* How many of the x1 bytes at x0 come before the first that is not ASCII. */
.globl NAME(ascii_end)
NAME(ascii_end):
  mov x8, x0
  add x9, x0, x1
  subs x1, x1, #64
  b.lt 2f
1:
  ldp q0, q1, [x0]
  ldp q2, q3, [x0, #32]
  orr v0.16b, v0.16b, v1.16b
  orr v2.16b, v2.16b, v3.16b
  orr v0.16b, v0.16b, v2.16b
  umaxv b0, v0.16b
  fmov w10, s0
  tbnz w10, #7, 2f
  add x0, x0, #64
  subs x1, x1, #64
  b.ge 1b
2:
  cmp x0, x9
  b.eq 3f
  ldrb w10, [x0]
  tbnz w10, #7, 3f
  add x0, x0, #1
  b 2b
3:
  sub x0, x0, x8
  ret
/* A character is in w8, and x6 is where it goes or the count of units. */
.macro PUT writes
  .if \writes
  strh w8, [x6], #2
  .else
  add x6, x6, #1
  cmp w8, w7
  csel w7, w8, w7, hi
  .endif
.endm
/* x0 to x9 are the bytes, w13 is -64, which is more than each byte that goes on
   with a character. The bits of a long character are checked at its end, as
   those that have too many bytes or are half of a pair are wrong. */
.macro UNITS writes
1:
  cmp x0, x9
  b.hs Lend\writes
  ldrsb w10, [x0]
  tbnz w10, #31, 3f
  sub x11, x9, x0
  cmp x11, #8
  b.lo 2f
  ldr d0, [x0]
  fmov x11, d0
  tst x11, #0x8080808080808080
  b.ne 2f
  add x0, x0, #8
  .if \writes
  ushll v0.8h, v0.8b, #0
  str q0, [x6], #16
  .else
  add x6, x6, #8
  .endif
  b 1b
2:
  add x0, x0, #1
  .if \writes
  strh w10, [x6], #2
  .else
  add x6, x6, #1
  .endif
  b 1b
3:
  and w10, w10, #255
  cmp w10, #0xe0
  b.hs 4f
  cmp w10, #0xc2
  b.lo 7f
  add x11, x0, #2
  cmp x11, x9
  b.hi 7f
  ldrsb w8, [x0, #1]
  cmp w8, w13
  b.ge 7f
  and w8, w8, #63
  bfi w8, w10, #6, #5
  mov x0, x11
  PUT \writes
  b 1b
4:
  cmp w10, #0xf0
  b.hs 5f
  add x11, x0, #3
  cmp x11, x9
  b.hi 7f
  ldrsb w12, [x0, #1]
  ldrsb w8, [x0, #2]
  cmp w12, w13
  ccmp w8, w13, #0, lt
  b.ge 7f
  and w8, w8, #63
  bfi w8, w12, #6, #6
  bfi w8, w10, #12, #4
  lsr w12, w8, #11
  cmp w12, #0
  ccmp w12, #27, #4, ne
  b.eq 7f
  mov x0, x11
  PUT \writes
  b 1b
5:
  cmp w10, #0xf4
  add x11, x0, #4
  ccmp x11, x9, #2, ls
  b.hi 7f
  ldrsb w12, [x0, #1]
  ldrsb w14, [x0, #2]
  ldrsb w8, [x0, #3]
  cmp w12, w13
  ccmp w14, w13, #0, lt
  ccmp w8, w13, #0, lt
  b.ge 7f
  and w8, w8, #63
  bfi w8, w14, #6, #6
  bfi w8, w12, #12, #6
  bfi w8, w10, #18, #3
  sub w12, w8, #16, lsl #12
  lsr w14, w12, #20
  cbnz w14, 7f
  mov x0, x11
  .if \writes
  mov w10, #0xd7c0
  add w14, w10, w8, lsr #10
  mov w10, #0xdc00
  bfxil w10, w12, #0, #10
  strh w14, [x6], #2
  strh w10, [x6], #2
  .else
  add x6, x6, #2
  cmp w8, w7
  csel w7, w8, w7, hi
  .endif
  b 1b
7:
  bl Lwrong
  cbz w12, 8f
  cbz x4, 8f
  str x11, [x4]
  b Lend\writes
8:
  tbz w2, #0, Loutside
  add x0, x0, x11
  mov w8, #0xfffd
  PUT \writes
  b 1b
.endm
/* Without x3 this counts the units, and leaves the highest character that is
   not ASCII at x5. */
.globl NAME(units)
NAME(units):
  stp x29, x30, [sp, #-16]!
  mov x29, sp
  add x9, x0, x1
  mov w13, #-64
  mov w7, #0
  mov x6, x3
  cbnz x3, Lwrite
  UNITS 0
Lwrite:
  UNITS 1
Lend0:
  cbz x5, 9f
  str w7, [x5]
9:
  mov x0, x6
  ldp x29, x30, [sp], #16
  ret
Lend1:
  sub x0, x6, x3
  asr x0, x0, #1
  ldp x29, x30, [sp], #16
  ret
Loutside:
  bl NAME(outside)
/* Of the wrong character at x0 that begins with w10, x11 is how many bytes
   could begin one. w12 tells whether it goes on after the end. */
Lwrong:
  mov x11, #1
  mov w12, #0
  sub w14, w10, #0xc2
  cmp w14, #0x32
  b.hi 2f
  mov w14, #0x80
  mov w15, #0xbf
  mov w16, #0xa0
  cmp w10, #0xe0
  csel w14, w16, w14, eq
  mov w16, #0x90
  cmp w10, #0xf0
  csel w14, w16, w14, eq
  mov w16, #0x9f
  cmp w10, #0xed
  csel w15, w16, w15, eq
  mov w16, #0x8f
  cmp w10, #0xf4
  csel w15, w16, w15, eq
1:
  add x16, x0, x11
  cmp x16, x9
  b.eq 3f
  ldrb w16, [x16]
  cmp w16, w14
  ccmp w16, w15, #2, hs
  b.hi 2f
  mov w14, #0x80
  mov w15, #0xbf
  add x11, x11, #1
  b 1b
2:
  ret
3:
  mov w12, #1
  ret
/* x19 is the text, x20 its length and x21 the count of bytes. A unit takes a
   byte, one more from 0x80 and another from 0x800. Each half of a pair takes
   two. */
.globl NAME(encode)
NAME(encode):
  stp x29, x30, [sp, #-48]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  str x21, [sp, #32]
  mov x19, x0
  mov x20, x1
  mov x21, x1
  movi v16.4s, #0
  movi v17.8h, #0x80
  movi v18.8h, #0x08, lsl #8
  movi v19.8h, #0xfc, lsl #8
  movi v20.8h, #0xd8, lsl #8
  movi v21.8h, #0xdc, lsl #8
  mov x8, x0
  subs x9, x1, #9
  b.lt 2f
1:
  ldur q1, [x8, #2]
  ldr q0, [x8], #16
  cmhs v2.8h, v0.8h, v17.8h
  cmhs v3.8h, v0.8h, v18.8h
  and v0.16b, v0.16b, v19.16b
  and v1.16b, v1.16b, v19.16b
  cmeq v0.8h, v0.8h, v20.8h
  cmeq v1.8h, v1.8h, v21.8h
  and v0.16b, v0.16b, v1.16b
  add v2.8h, v2.8h, v3.8h
  add v0.8h, v0.8h, v0.8h
  sub v2.8h, v2.8h, v0.8h
  sadalp v16.4s, v2.8h
  subs x9, x9, #8
  b.ge 1b
  saddlv d16, v16.4s
  fmov x10, d16
  sub x21, x21, x10
2:
  adds x9, x9, #9
  b.eq 4f
3:
  ldrh w10, [x8], #2
  cmp w10, #0x80
  cinc x21, x21, hs
  cmp w10, #0x800
  cinc x21, x21, hs
  subs x9, x9, #1
  b.eq 4f
  lsr w10, w10, #10
  cmp w10, #0x36
  b.ne 3b
  ldrh w10, [x8]
  lsr w10, w10, #10
  cmp w10, #0x37
  b.ne 3b
  sub x21, x21, #2
  b 3b
4:
  add x0, x21, #16
  bl NAME(malloc)
  cbz x0, Lexhausted
  str x21, [x0]
  strb wzr, [x0, #8]
  add x8, x0, #16
  add x9, x19, x20, lsl #1
5:
  cmp x19, x9
  b.hs 9f
  ldrh w10, [x19], #2
  cmp w10, #0x80
  b.hs 6f
  strb w10, [x8], #1
  b 5b
6:
  cmp w10, #0x800
  b.hs 7f
  mov w11, #0x80c0
  bfxil w11, w10, #6, #5
  bfi w11, w10, #8, #6
  strh w11, [x8], #2
  b 5b
7:
  lsr w11, w10, #11
  cmp w11, #27
  b.eq Lhalf
8:
  mov w11, #0x80e0
  bfxil w11, w10, #12, #4
  ubfx w12, w10, #6, #6
  orr w11, w11, w12, lsl #8
  and w12, w10, #63
  orr w12, w12, #0x80
  strh w11, [x8], #2
  strb w12, [x8], #1
  b 5b
Lhalf:
  tbnz w10, #10, 1f
  cmp x19, x9
  b.eq 1f
  ldrh w11, [x19]
  lsr w12, w11, #10
  cmp w12, #0x37
  b.ne 1f
  add x19, x19, #2
  and w11, w11, #0x3ff
  bfi w11, w10, #10, #10
  add w10, w11, #16, lsl #12
  mov w11, #0x80f0
  movk w11, #0x8080, lsl #16
  bfxil w11, w10, #18, #3
  ubfx w12, w10, #12, #6
  orr w11, w11, w12, lsl #8
  ubfx w12, w10, #6, #6
  orr w11, w11, w12, lsl #16
  and w12, w10, #63
  orr w11, w11, w12, lsl #24
  str w11, [x8], #4
  b 5b
1:
  mov w10, #0xfffd
  b 8b
9:
  ldr x21, [sp, #32]
  ldp x19, x20, [sp, #16]
  ldp x29, x30, [sp], #48
  ret
Lexhausted:
  bl NAME(exhausted)
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
/* How many of the rsi bytes at rdi come before the first that is not ASCII. */
.globl NAME(ascii_end)
NAME(ascii_end):
  xor %eax, %eax
  mov %rsi, %rcx
  sub $64, %rcx
  jl 2f
.p2align 4
1:
  movdqu (%rdi,%rax), %xmm0
  movdqu 16(%rdi,%rax), %xmm1
  movdqu 32(%rdi,%rax), %xmm2
  movdqu 48(%rdi,%rax), %xmm3
  por %xmm1, %xmm0
  por %xmm3, %xmm2
  por %xmm2, %xmm0
  pmovmskb %xmm0, %edx
  test %edx, %edx
  jne 2f
  add $64, %rax
  cmp %rcx, %rax
  jle 1b
2:
  cmp %rsi, %rax
  je 3f
  cmpb $0, (%rdi,%rax)
  jl 3f
  inc %rax
  jmp 2b
3:
  ret
/* A character is in eax, and rbx is where it goes or the count of units. */
.macro PUT writes
  .if \writes
  mov %ax, (%rbx)
  add $2, %rbx
  .else
  inc %rbx
  cmp %r12d, %eax
  cmova %eax, %r12d
  .endif
.endm
/* rdi to rsi are the bytes. The bits of a long character are checked at its
   end, as those that have too many bytes or are half of a pair are wrong. */
.macro UNITS writes
.p2align 4
1:
  cmp %rsi, %rdi
  jae .Lend\writes
  movzbl (%rdi), %eax
  test %al, %al
  js 3f
  lea 8(%rdi), %r11
  cmp %rsi, %r11
  ja 2f
  movq (%rdi), %xmm0
  pmovmskb %xmm0, %r10d
  test %r10d, %r10d
  jne 2f
  mov %r11, %rdi
  .if \writes
  punpcklbw %xmm7, %xmm0
  movups %xmm0, (%rbx)
  add $16, %rbx
  .else
  add $8, %rbx
  .endif
  jmp 1b
2:
  inc %rdi
  .if \writes
  mov %ax, (%rbx)
  add $2, %rbx
  .else
  inc %rbx
  .endif
  jmp 1b
3:
  mov %eax, %r10d
  cmp $0xe0, %eax
  jae 4f
  cmp $0xc2, %eax
  jb 7f
  lea 2(%rdi), %r11
  cmp %rsi, %r11
  ja 7f
  movzbl 1(%rdi), %r14d
  xor $0x80, %r14d
  cmp $63, %r14d
  ja 7f
  and $31, %eax
  shl $6, %eax
  or %r14d, %eax
  mov %r11, %rdi
  PUT \writes
  jmp 1b
4:
  cmp $0xf0, %eax
  jae 5f
  lea 3(%rdi), %r11
  cmp %rsi, %r11
  ja 7f
  movzbl 1(%rdi), %r14d
  movzbl 2(%rdi), %r13d
  xor $0x80, %r14d
  xor $0x80, %r13d
  and $15, %eax
  shl $12, %eax
  mov %r14d, %r15d
  shl $6, %r15d
  or %r15d, %eax
  or %r13d, %eax
  or %r14d, %r13d
  cmp $63, %r13d
  ja 7f
  mov %eax, %r15d
  shr $11, %r15d
  je 7f
  cmp $27, %r15d
  je 7f
  mov %r11, %rdi
  PUT \writes
  jmp 1b
5:
  cmp $0xf4, %eax
  ja 7f
  lea 4(%rdi), %r11
  cmp %rsi, %r11
  ja 7f
  and $7, %eax
  xor %r15d, %r15d
  .irp at, 1, 2, 3
  movzbl \at(%rdi), %r13d
  xor $0x80, %r13d
  shl $6, %eax
  or %r13d, %r15d
  or %r13d, %eax
  .endr
  cmp $63, %r15d
  ja 7f
  lea -0x10000(%rax), %r15d
  cmp $0x100000, %r15d
  jae 7f
  mov %r11, %rdi
  .if \writes
  shr $10, %eax
  and $0x3ff, %r15d
  add $0xd7c0, %eax
  add $0xdc00, %r15d
  mov %ax, (%rbx)
  mov %r15w, 2(%rbx)
  add $4, %rbx
  .else
  add $2, %rbx
  cmp %r12d, %eax
  cmova %eax, %r12d
  .endif
  jmp 1b
7:
  call .Lwrong
  test %r15d, %r15d
  je 8f
  test %r8, %r8
  je 8f
  mov %r11, (%r8)
  jmp .Lend\writes
8:
  test %dl, %dl
  je .Loutside
  add %r11, %rdi
  mov $0xfffd, %eax
  PUT \writes
  jmp 1b
.endm
/* Without rcx this counts the units, and leaves the highest character that is
   not ASCII at r9. */
.p2align 4
.globl NAME(units)
NAME(units):
  push %rbx
  push %r12
  push %r13
  push %r14
  push %r15
  add %rdi, %rsi
  xor %r12d, %r12d
  pxor %xmm7, %xmm7
  mov %rcx, %rbx
  test %rcx, %rcx
  jne .Lwrite
  UNITS 0
.Lwrite:
  UNITS 1
.Lend0:
  mov %rbx, %rax
  test %r9, %r9
  je .Lreturn
  mov %r12d, (%r9)
  jmp .Lreturn
.Lend1:
  mov %rbx, %rax
  sub %rcx, %rax
  shr $1, %rax
.Lreturn:
  pop %r15
  pop %r14
  pop %r13
  pop %r12
  pop %rbx
  ret
.Loutside:
  call outside
/* Of the wrong character at rdi that begins with r10, r11 is how many bytes
   could begin one. r15 tells whether it goes on after the end. */
.Lwrong:
  mov $1, %r11d
  xor %r15d, %r15d
  lea -0xc2(%r10), %eax
  cmp $0x32, %eax
  ja 2f
  mov $0x80, %r13d
  mov $0xbf, %r14d
  mov $0xa0, %eax
  cmp $0xe0, %r10d
  cmove %eax, %r13d
  mov $0x90, %eax
  cmp $0xf0, %r10d
  cmove %eax, %r13d
  mov $0x9f, %eax
  cmp $0xed, %r10d
  cmove %eax, %r14d
  mov $0x8f, %eax
  cmp $0xf4, %r10d
  cmove %eax, %r14d
1:
  lea (%rdi,%r11), %rax
  cmp %rsi, %rax
  je 3f
  movzbl (%rax), %eax
  cmp %r13d, %eax
  jb 2f
  cmp %r14d, %eax
  ja 2f
  mov $0x80, %r13d
  mov $0xbf, %r14d
  inc %r11
  jmp 1b
2:
  ret
3:
  inc %r15d
  ret
.macro WORDS value, to
  mov $\value * 0x10001, %eax
  movd %eax, \to
  pshufd $0, \to, \to
.endm
/* rbx is the text, rbp its length and r12 the count of bytes. A unit takes a
   byte, one more from 0x80 and another from 0x800. Each half of a pair takes
   two. */
.p2align 4
.globl NAME(encode)
NAME(encode):
  push %rbx
  push %rbp
  push %r12
  mov %rdi, %rbx
  mov %rsi, %rbp
  mov %rsi, %r12
  xor %ecx, %ecx
  cmp $9, %rsi
  jl 3f
  pxor %xmm0, %xmm0
  pxor %xmm8, %xmm8
  WORDS 0x007f, %xmm9
  WORDS 0x07ff, %xmm10
  WORDS 0xfc00, %xmm11
  WORDS 0xd800, %xmm12
  WORDS 0xdc00, %xmm13
  WORDS 0x0001, %xmm14
  lea -9(%rbp), %rdx
.p2align 4
1:
  movdqu (%rbx,%rcx,2), %xmm1
  movdqu 2(%rbx,%rcx,2), %xmm2
  movdqa %xmm1, %xmm3
  movdqa %xmm1, %xmm4
  psubusw %xmm9, %xmm3
  psubusw %xmm10, %xmm4
  pcmpeqw %xmm8, %xmm3
  pcmpeqw %xmm8, %xmm4
  pand %xmm11, %xmm1
  pand %xmm11, %xmm2
  pcmpeqw %xmm12, %xmm1
  pcmpeqw %xmm13, %xmm2
  pand %xmm2, %xmm1
  paddw %xmm4, %xmm3
  paddw %xmm1, %xmm1
  paddw %xmm1, %xmm3
  pmaddwd %xmm14, %xmm3
  paddd %xmm3, %xmm0
  add $8, %rcx
  cmp %rdx, %rcx
  jle 1b
/* The sum counts down from three bytes for each unit. */
  pshufd $0x4e, %xmm0, %xmm1
  paddd %xmm1, %xmm0
  pshufd $0x55, %xmm0, %xmm1
  paddd %xmm1, %xmm0
  movd %xmm0, %eax
  cltq
  lea (%rax,%rcx,2), %rax
  add %rax, %r12
3:
  cmp %rbp, %rcx
  je 4f
  movzwl (%rbx,%rcx,2), %eax
  inc %rcx
  cmp $0x80, %eax
  jb 3b
  inc %r12
  cmp $0x800, %eax
  jb 3b
  inc %r12
  cmp %rbp, %rcx
  je 4f
  shr $10, %eax
  cmp $0x36, %eax
  jne 3b
  movzwl (%rbx,%rcx,2), %eax
  shr $10, %eax
  cmp $0x37, %eax
  jne 3b
  sub $2, %r12
  jmp 3b
4:
  lea 16(%r12), %rdi
  call malloc@PLT
  test %rax, %rax
  je .Lexhausted
  mov %r12, (%rax)
  movb $0, 8(%rax)
  lea 16(%rax), %rdi
  lea (%rbx,%rbp,2), %rsi
.p2align 4
5:
  cmp %rsi, %rbx
  jae 9f
  movzwl (%rbx), %ecx
  add $2, %rbx
  cmp $0x80, %ecx
  jae 6f
  mov %cl, (%rdi)
  inc %rdi
  jmp 5b
6:
  mov %ecx, %edx
  and $63, %edx
  or $0x80, %edx
  cmp $0x800, %ecx
  jae 7f
  shr $6, %ecx
  or $0xc0, %ecx
  mov %cl, (%rdi)
  mov %dl, 1(%rdi)
  add $2, %rdi
  jmp 5b
7:
  mov %ecx, %r8d
  shr $11, %r8d
  cmp $27, %r8d
  je .Lhalf
8:
  mov %ecx, %r8d
  shr $6, %ecx
  shr $12, %r8d
  and $63, %ecx
  or $0xe0, %r8d
  or $0x80, %ecx
  mov %r8b, (%rdi)
  mov %cl, 1(%rdi)
  mov %dl, 2(%rdi)
  add $3, %rdi
  jmp 5b
.Lhalf:
  test $0x400, %ecx
  jne 1f
  cmp %rsi, %rbx
  je 1f
  movzwl (%rbx), %edx
  mov %edx, %r8d
  shr $10, %r8d
  cmp $0x37, %r8d
  jne 1f
  add $2, %rbx
  and $0x3ff, %ecx
  and $0x3ff, %edx
  shl $10, %ecx
  lea 0x10000(%rcx,%rdx), %ecx
  .irp at, 3, 2, 1
  mov %ecx, %edx
  and $63, %edx
  or $0x80, %edx
  mov %dl, \at(%rdi)
  shr $6, %ecx
  .endr
  or $0xf0, %ecx
  mov %cl, (%rdi)
  add $4, %rdi
  jmp 5b
1:
  mov $0xfffd, %ecx
  mov $0xbd, %edx
  jmp 8b
9:
  pop %r12
  pop %rbp
  pop %rbx
  ret
.Lexhausted:
  call exhausted
```
