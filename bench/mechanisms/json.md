# JSON values

A document has 100 records with a number, a name, two tags, a price and a truth
value. The programs [decode](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/convert/json.dart#L120-L157) it
(`decode`), decode it with [a function that sees each
value](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/convert/json.dart#L120-L157) and counts it
(`reviver`), and encode the values again (`encode`). UTF-8 is [measured
alone](utf8.md).

A decoded list has 100 records, and the number of the last is 99, which gives
199 for each round. The function sees five values and two tags for each record,
the record itself and the whole list: 801 calls. Python computed the length of
the text without spaces.

The C makes the same tree. A value has its type and a word, a String its own
copy of the units, a list doubles its storage and a record keeps the order of
its keys and replaces the value of a key that occurs again. It has up to eight
keys, which are compared one by one. The nodes of a round are taken in order and
given back together. A number with at most 15 digits is exact after one
division, and one that is a whole number of thousandths is written as such. All
other numbers go through `strtod` and `snprintf`.

## Native measurements

At [8e4a5d6ec](https://github.com/medz/dartc/commit/8e4a5d6ec) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, a tenth of that for 50,000 rounds, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `decode 5000` | 267 M | 208 M | 1.28 | 66.9 ms | 48.0 ms | 1.39 |
| `reviver 5000` | 271 M | 212 M | 1.28 | 68.2 ms | 49.1 ms | 1.39 |
| `encode 5000` | 182 M | 164 M | 1.11 | 48.4 ms | 43.8 ms | 1.11 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.3 / 1.3 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 47,856 / 6,984 | 49,200 / 7,360 | 53,136 / 7,589 |
| File | 98,886 / 34,704 | 90,768 / 71,888 | 93,640 / 21,056 |

The first record is a table that hashes its keys, where the C compares them. The
others have the names of the record before them, so they share its table and
take two allocations, for the map and for its values, where the C has one. A
call finds the next unit that is no space, about 27 times for each record, and
with the code for texts that takes a third of the samples of `decode`. Clearing
storage with a call of the C library takes 7 percent. The parser asks for the
width of the text at each unit outside of texts. When encoding, a call reads
each entry of a map from its table, each list and map is compared with those
around it, and the class of a value is compared with those of texts, numbers,
lists and maps in turn. The C jumps by the tag of a value.

### Linux x64

At [cef474d](https://github.com/medz/dartc/commit/cef474d) on a native Linux
x64 host that others share, so its times spread by a tenth and more and none are
here. The instructions that run are the same each time. Valgrind counted them
for 300 rounds, and the C is that of clang 18 with `-O2`.

| Input | dartc | C | dartc / C |
| --- | ---: | ---: | ---: |
| `decode 300` | 90.2 M | 63.4 M | 1.42 |
| `encode 300` | 63.2 M | 47.5 M | 1.33 |

A round of `decode` takes 300,000 instructions and that of the C 211,000.
Reading the texts takes 80,000 in both. Of the others, the 2,803 calls that
find the next unit that is no space take 11 percent, allocating and clearing
through calls 14 percent, and what the parser keeps on the stack 5 percent. An
array of references takes 62 instructions where the C takes 5, since its
storage is cleared before the elements are copied into it.

Each of these was tried or counted, and none makes the program faster without
making it larger:

| Change | Instructions | Bytes of code |
| --- | ---: | ---: |
| The loop over spaces in a function of its own | -1.9 % | +16 |
| The first unit read where the call was | about -5 % | about +20 for each call |
| An array that is filled at once is not cleared | about -2.3 % | about +50 |
| A value kept in a register is not read again from the stack | -0.3 % | fewer |
| The map before a list is not looked for | -0.5 % | none |

The first was built and measured. The others are counted from the instructions
of the program as it is. None of them alone is faster without more bytes.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `decode 5000` | 212 M | 186 M | 0.88 | 48.9 ms | 45.2 ms | 0.92 |
| `reviver 5000` | 218 M | 193 M | 0.88 | 50.2 ms | 46.1 ms | 0.92 |
| `encode 5000` | 170 M | 124 M | 0.73 | 44.7 ms | 36.4 ms | 0.81 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 6,984 / 7,128 | 7,360 / 7,504 | 7,589 / 7,893 |
| File | 34,712 / 34,744 | 71,888 / 71,952 | 21,056 / 21,056 |

The assembly replaces the reading and the writing of a text without escapes, as
most are, and shares the parser. It takes a branch for each of the first 16
units, whose predictions tell the end of a short text sooner than a comparison
of vectors, and then vectors.

The C of both tables was measured again when the assembly was written.

## Program and expected output

```dart program.dart
// Arguments: decode 5000
// Arguments: reviver 5000
// Arguments: encode 5000

import 'dart:convert';

void main(List<String> args) {
  final kind = args[0], rounds = int.parse(args[1]);
  final value = [
    for (var i = 0; i < 100; i++)
      {
        'id': i,
        'name': 'item $i',
        'tags': ['new', 'tag$i'],
        'price': i + 0.25,
        'sold': i.isEven,
      },
  ];
  final text = jsonEncode(value);
  var total = 0, calls = 0;
  for (var round = 0; round < rounds; round++) {
    if (kind == 'encode') {
      total += jsonEncode(value).length;
    } else {
      final decoded = kind == 'decode'
          ? jsonDecode(text)
          : jsonDecode(
              text,
              reviver: (_, value) {
                calls++;
                return value;
              },
            );
      final records = decoded as List<Object?>;
      final last = records.last as Map<String, Object?>;
      total += records.length + (last['id'] as int);
    }
  }
  print(total + calls);
}
```

```text stdout.decode
995000
```

```text stdout.reviver
5000000
```

```text stdout.encode
38055000
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t run(Heap *, const char *, int64_t, int64_t, char);
int main(int argc, char **argv) {
  Heap heap = reserve();
  char *text = take(&heap, 1 << 16), *to = text;
  for (int i = 0; i < 100; i++) {
    to += sprintf(to, "%c{\"id\":%d,\"name\":\"item %d\",\"tags\":[\"new\",\"tag%d\"],"
        "\"price\":%d.25,\"sold\":%s}", i ? ',' : '[', i, i, i, i,
        i & 1 ? "false" : "true");
  }
  *to++ = ']';
  *to = 0;
  long long total = run(&heap, text, to - text, input(argv[2]), argv[1][0]);
  printf("%lld\n", total);
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef struct Text { int64_t length; const char *units; } Text;
typedef struct Value {
  enum { NOTHING, BOOL, INTEGER, DOUBLE, STRING, LIST, RECORD } type;
  union {
    bool truth;
    int64_t integer;
    double number;
    const Text *text;
    struct List *list;
    struct Record *record;
  };
} Value;
typedef struct List { int64_t length, capacity; Value *values; } List;
typedef struct Field { const Text *key; Value value; } Field;
typedef struct Record { int64_t length; Field fields[8]; } Record;
typedef Value Reviver(int64_t *calls, Value value);
typedef struct Parser {
  Heap heap;
  const char *at, *end;
  Reviver *reviver;
  int64_t calls;
} Parser;
static void space(Parser *p) {
  while (p->at < p->end &&
         (*p->at == ' ' || *p->at == '\n' || *p->at == '\t' || *p->at == '\r'))
    p->at++;
}
static bool accept(Parser *p, char unit) {
  space(p);
  if (p->at == p->end || *p->at != unit) return false;
  p->at++;
  return true;
}
static void expect(Parser *p, char unit) {
  if (!accept(p, unit)) outside();
}
static void word(Parser *p, const char *word) {
  size_t length = strlen(word);
  if ((size_t)(p->end - p->at) < length || memcmp(p->at, word, length))
    outside();
  p->at += length;
}
static int hex(char unit) {
  int digit = unit >= '0' && unit <= '9' ? unit - '0' : (unit | 32) - 'a' + 10;
  if (digit < 0 || digit > 15) outside();
  return digit;
}
/* A text without escapes is copied as it is. Only units below 256 occur. */
const Text *escaped_string(Parser *p) {
  const char *start = p->at, *end = start;
  while (end < p->end && *end != '"') {
    if ((unsigned char)*end < 32) outside();
    end += *end == '\\' ? 2 : 1;
  }
  if (end >= p->end) outside();
  Text *text = take(&p->heap, sizeof(Text));
  char *to = take(&p->heap, (end - start + 7) & ~7);
  text->units = to;
  p->at = end + 1;
  while (start < end) {
    char unit = *start++;
    if (unit == '\\') {
      static const char from[] = "\"\\/bfnrt", units[] = "\"\\/\b\f\n\r\t";
      const char *found;
      unit = *start++;
      if (unit == 'u') {
        if (end - start < 4) outside();
        unit = hex(start[2]) << 4 | hex(start[3]);
        start += 4;
      } else if ((found = strchr(from, unit))) {
        unit = units[found - from];
      } else {
        outside();
      }
    }
    *to++ = unit;
  }
  text->length = to - text->units;
  return text;
}
HOT const Text *string(Parser *p) {
  const char *start = p->at, *end = start;
  while (end < p->end && *end != '"') {
    if ((unsigned char)*end < 32) outside();
    if (*end == '\\') return escaped_string(p);
    end++;
  }
  if (end >= p->end) outside();
  Text *text = take(&p->heap, sizeof(Text));
  char *to = take(&p->heap, (end - start + 7) & ~7);
  *text = (Text){end - start, to};
  p->at = end + 1;
  memcpy(to, start, end - start);
  return text;
}
static bool digit(const Parser *p) {
  return p->at < p->end && *p->at >= '0' && *p->at <= '9';
}
static Value number(Parser *p) {
  static const double powers[] = {1,   1e1, 1e2,  1e3,  1e4,  1e5,  1e6,  1e7,
                                  1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15};
  const char *start = p->at;
  bool negative = p->at < p->end && *p->at == '-', whole = true;
  int64_t value = 0;
  int digits = 0, places = 0;
  p->at += negative;
  if (!digit(p) || (*p->at == '0' && p->at + 1 < p->end && p->at[1] >= '0' &&
                    p->at[1] <= '9'))
    outside();
  for (; digit(p); digits++) value = value * 10 + (*p->at++ - '0');
  if (p->at < p->end && *p->at == '.') {
    whole = false;
    p->at++;
    if (!digit(p)) outside();
    for (; digit(p); digits++, places++) value = value * 10 + (*p->at++ - '0');
  }
  bool exponent = p->at < p->end && (*p->at | 32) == 'e';
  if (exponent || digits > (whole ? 18 : 15)) {
    char *end;
    double parsed = strtod(start, &end);
    p->at = end;
    return (Value){DOUBLE, .number = parsed};
  }
  if (whole) return (Value){INTEGER, .integer = negative ? -value : value};
  double result = value / powers[places];
  return (Value){DOUBLE, .number = negative ? -result : result};
}
static Value parse(Parser *p);
static Value revived(Parser *p, Value value) {
  return p->reviver ? p->reviver(&p->calls, value) : value;
}
static Value list(Parser *p) {
  List *list = take(&p->heap, sizeof(List));
  *list = (List){0, 4, take(&p->heap, 4 * sizeof(Value))};
  if (accept(p, ']')) return (Value){LIST, .list = list};
  do {
    if (list->length == list->capacity) {
      list->values =
          widen(&p->heap, list->values, list->capacity * sizeof(Value));
      list->capacity *= 2;
    }
    Value value = revived(p, parse(p));
    list->values[list->length++] = value;
  } while (accept(p, ','));
  expect(p, ']');
  return (Value){LIST, .list = list};
}
static bool same(const Text *a, const Text *b) {
  return a->length == b->length && memcmp(a->units, b->units, a->length) == 0;
}
static Field *field(Record *record, const Text *key) {
  int64_t i = 0;
  while (i < record->length && !same(record->fields[i].key, key)) i++;
  return &record->fields[i];
}
static Value record(Parser *p) {
  Record *record = take(&p->heap, sizeof(Record));
  record->length = 0;
  if (accept(p, '}')) return (Value){RECORD, .record = record};
  do {
    expect(p, '"');
    const Text *key = string(p);
    expect(p, ':');
    Value value = revived(p, parse(p));
    Field *place = field(record, key);
    if (place == record->fields + 8) exhausted();
    if (place == record->fields + record->length) record->length++;
    *place = (Field){key, value};
  } while (accept(p, ','));
  expect(p, '}');
  return (Value){RECORD, .record = record};
}
static Value parse(Parser *p) {
  space(p);
  if (p->at == p->end) outside();
  switch (*p->at) {
    case '{': p->at++; return record(p);
    case '[': p->at++; return list(p);
    case '"': p->at++; return (Value){STRING, .text = string(p)};
    case 't': word(p, "true"); return (Value){BOOL, .truth = true};
    case 'f': word(p, "false"); return (Value){BOOL, .truth = false};
    case 'n': word(p, "null"); return (Value){NOTHING, .integer = 0};
    default: return number(p);
  }
}
static __attribute__((noinline)) Value decode(
    Parser *p, const char *text, int64_t length) {
  p->at = text;
  p->end = text + length;
  Value value = revived(p, parse(p));
  space(p);
  if (p->at != p->end) outside();
  return value;
}
typedef struct Output { Heap *heap; char *units; int64_t length, capacity; } Output;
static char *room(Output *to, int64_t count) {
  while (to->length + count > to->capacity) {
    to->units = widen(to->heap, to->units, to->capacity);
    to->capacity *= 2;
  }
  char *start = to->units + to->length;
  to->length += count;
  return start;
}
static void put(Output *to, const char *units, int64_t length) {
  memcpy(room(to, length), units, length);
}
void quote_escaped(Output *to, const Text *text) {
  *room(to, 1) = '"';
  int64_t start = 0;
  for (int64_t i = 0; i < text->length; i++) {
    unsigned char unit = text->units[i];
    if (unit >= 32 && unit != '"' && unit != '\\') continue;
    char escape[8];
    put(to, text->units + start, i - start);
    put(to, escape, unit < 32 ? sprintf(escape, "\\u%04x", unit)
                              : sprintf(escape, "\\%c", unit));
    start = i + 1;
  }
  put(to, text->units + start, text->length - start);
  *room(to, 1) = '"';
}
HOT void quote(Output *to, const Text *text) {
  for (int64_t i = 0; i < text->length; i++) {
    unsigned char unit = text->units[i];
    if (unit < 32 || unit == '"' || unit == '\\') {
      quote_escaped(to, text);
      return;
    }
  }
  char *units = room(to, text->length + 2);
  *units++ = '"';
  memcpy(units, text->units, text->length);
  units[text->length] = '"';
}
static void decimal(Output *to, int64_t value) {
  char digits[20];
  int at = 20;
  uint64_t rest = value < 0 ? -(uint64_t)value : (uint64_t)value;
  do digits[--at] = '0' + rest % 10;
  while (rest /= 10);
  if (value < 0) digits[--at] = '-';
  put(to, digits + at, 20 - at);
}
static void real(Output *to, double value) {
  double scaled = value * 1000;
  if (fabs(scaled) < 1e15 && scaled == (double)(int64_t)scaled &&
      (int64_t)scaled / 1000.0 == value && value != 0) {
    int64_t all = scaled, part = llabs(all % 1000);
    if (all < 0 && all > -1000) *room(to, 1) = '-';
    decimal(to, all / 1000);
    char *digits = room(to, 4);
    digits[0] = '.';
    for (int i = 3; i > 0; i--, part /= 10) digits[i] = '0' + part % 10;
    while (to->units[to->length - 1] == '0' && to->units[to->length - 2] != '.')
      to->length--;
    return;
  }
  char digits[32];
  int length = 0;
  if (!isfinite(value)) outside();
  for (int precision = 15; precision < 18; precision++) {
    length = snprintf(digits, sizeof digits, "%.*g", precision, value);
    if (strtod(digits, NULL) == value) break;
  }
  put(to, digits, length);
}
static void write(Output *to, Value value) {
  switch (value.type) {
    case NOTHING: put(to, "null", 4); break;
    case BOOL: put(to, value.truth ? "true" : "false", value.truth ? 4 : 5); break;
    case INTEGER: decimal(to, value.integer); break;
    case DOUBLE: real(to, value.number); break;
    case STRING: quote(to, value.text); break;
    case LIST:
      *room(to, 1) = '[';
      for (int64_t i = 0; i < value.list->length; i++) {
        if (i > 0) *room(to, 1) = ',';
        write(to, value.list->values[i]);
      }
      *room(to, 1) = ']';
      break;
    case RECORD:
      *room(to, 1) = '{';
      for (int64_t i = 0; i < value.record->length; i++) {
        if (i > 0) *room(to, 1) = ',';
        quote(to, value.record->fields[i].key);
        *room(to, 1) = ':';
        write(to, value.record->fields[i].value);
      }
      *room(to, 1) = '}';
      break;
  }
}
static __attribute__((noinline)) Text encode(Heap *heap, Value value) {
  Output to = {heap, take(heap, 64), 0, 64};
  write(&to, value);
  char *units = take(heap, to.length);
  memcpy(units, to.units, to.length);
  return (Text){to.length, units};
}
static Value count(int64_t *calls, Value value) {
  ++*calls;
  return value;
}
int64_t run(Heap *heap, const char *text, int64_t length, int64_t rounds,
            char kind) {
  int64_t total = 0, calls = 0;
  Parser first = {.heap = *heap};
  Value value = decode(&first, text, length);
  Heap after = first.heap;
  static const Text id = {2, "id"};
  for (int64_t round = 0; round < rounds; round++) {
    Heap own = after;
    if (kind == 'e') {
      total += encode(&own, value).length;
      continue;
    }
    Parser parser = {.heap = own, .reviver = kind == 'r' ? count : NULL};
    Value decoded = decode(&parser, text, length);
    calls += parser.calls;
    if (decoded.type != LIST || decoded.list->length == 0) outside();
    Value last = decoded.list->values[decoded.list->length - 1];
    if (last.type != RECORD) outside();
    Field *found = field(last.record, &id);
    if (found->value.type != INTEGER) outside();
    total += decoded.list->length + found->value.integer;
  }
  return total + calls;
}
```

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
Loutside:
  bl NAME(outside)
Lexhausted:
  bl NAME(exhausted)
.macro SPECIALS
  movi v16.8b, #32
  movi v17.8b, #'"'
  movi v18.8b, #'\\'
.endm
/* Sets a byte of \to for each unit of d0 that a text has to escape. */
.macro SPECIAL to
  cmhi v1.8b, v16.8b, v0.8b
  cmeq v2.8b, v0.8b, v17.8b
  cmeq v3.8b, v0.8b, v18.8b
  orr v1.8b, v1.8b, v2.8b
  orr v1.8b, v1.8b, v3.8b
  fmov \to, d1
.endm
/* x0 is the parser. x8 to x9 is the input from the text on, and x10 where it
   ends. A branch for each of the first units foretells the end of a short text,
   for which what follows would wait after a comparison of eight. */
.globl NAME(string)
NAME(string):
  stp x29, x30, [sp, #-16]!
  mov x29, sp
  ldp x8, x9, [x0, #16]
  mov x10, x8
  add x11, x8, #16
  cmp x11, x9
  csel x11, x11, x9, lo
1:
  cmp x10, x11
  b.eq 2f
  ldrb w12, [x10]
  cmp w12, #'"'
  b.eq 3f
  mov w13, #'\\'
  cmp w12, w13
  ccmp w12, #31, #0, ne
  b.ls 7f
  add x10, x10, #1
  b 1b
2:
  cmp x10, x9
  b.eq Loutside
  mov x11, x9
  SPECIALS
6:
  sub x12, x9, x10
  cmp x12, #8
  b.lo 1b
  ldr d0, [x10]
  SPECIAL x12
  add x10, x10, #8
  cbz x12, 6b
  rbit x12, x12
  clz x12, x12
  sub x10, x10, #8
  add x10, x10, x12, lsr #3
  b 1b
3:
/* The words of the text go to the heap, whose memory is taken in words. */
  ldp x3, x4, [x0]
  sub x2, x10, x8
  add x5, x2, #23
  and x5, x5, #-8
  sub x4, x4, x3
  cmp x4, x5
  b.lo Lexhausted
  add x6, x3, x5
  add x7, x3, #16
  stp x2, x7, [x3]
  str x6, [x0]
  add x10, x10, #1
  str x10, [x0, #16]
  mov x0, x3
  sub x5, x5, #16
  sub x9, x9, x8
  cmp x9, x5
  b.lo 5f
4:
  cmp x7, x6
  b.eq 8f
  ldr x5, [x8], #8
  str x5, [x7], #8
  b 4b
5:
  cbz x2, 8f
  ldrb w5, [x8], #1
  strb w5, [x7], #1
  sub x2, x2, #1
  b 5b
7:
  cmp w12, #'\\'
  b.ne Loutside
  ldp x29, x30, [sp], #16
  b NAME(escaped_string)
8:
  ldp x29, x30, [sp], #16
  ret
/* x0 is the output and x1 the text. x2 and x3 are the length and the units, x5
   the length of the output and x8 where the units go. */
.globl NAME(quote)
NAME(quote):
  ldp x2, x3, [x1]
  ldp x4, x5, [x0, #8]
  ldr x6, [x0, #24]
  add x7, x5, x2
  add x9, x7, #10
  cmp x9, x6
  b.hi 6f
  SPECIALS
  mov w9, #'"'
  strb w9, [x4, x5]
  add x8, x4, x5
  add x8, x8, #1
  subs x10, x2, #8
  b.lo 3f
/* The last eight units of a length that is no multiple are read again. */
  mov x11, #0
1:
  ldr d0, [x3, x11]
  SPECIAL x12
  cbnz x12, 6f
  str d0, [x8, x11]
  cmp x11, x10
  b.eq 5f
  add x11, x11, #8
  cmp x11, x10
  csel x11, x10, x11, hi
  b 1b
/* Fewer than eight are put together in one word, with spaces after them. */
3:
  mov x12, #0x2020202020202020
  lsl x13, x2, #3
  lsl x12, x12, x13
  tbz x2, #2, 4f
  ldr w14, [x3]
  sub x11, x2, #4
  ldr w15, [x3, x11]
  lsl x11, x11, #3
  lsl x15, x15, x11
  orr x12, x12, x14
  orr x12, x12, x15
  b 2f
4:
  cbz x2, 2f
  ldrb w14, [x3]
  lsr x11, x2, #1
  ldrb w15, [x3, x11]
  lsl x11, x11, #3
  lsl x15, x15, x11
  orr x12, x12, x14
  orr x12, x12, x15
  sub x11, x2, #1
  ldrb w15, [x3, x11]
  lsl x11, x11, #3
  lsl x15, x15, x11
  orr x12, x12, x15
2:
  fmov d0, x12
  SPECIAL x12
  cbnz x12, 6f
  str d0, [x8]
5:
  strb w9, [x8, x2]
  add x7, x7, #2
  str x7, [x0, #16]
  ret
6:
  b NAME(quote_escaped)
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
.macro UNITS value, to
  movabs $\value * 0x0101010101010101, %rax
  movq %rax, \to
.endm
.macro SPECIALS
  UNITS 31, %xmm5
  UNITS '"', %xmm6
  UNITS '\\', %xmm7
.endm
/* Sets a bit of eax for each unit of xmm0 that a text has to escape. */
.macro SPECIAL
  movdqa %xmm0, %xmm1
  movdqa %xmm0, %xmm2
  movdqa %xmm0, %xmm3
  pminub %xmm5, %xmm1
  pcmpeqb %xmm6, %xmm2
  pcmpeqb %xmm0, %xmm1
  pcmpeqb %xmm7, %xmm3
  por %xmm2, %xmm1
  por %xmm3, %xmm1
  pmovmskb %xmm1, %eax
  and $255, %eax
.endm
/* rdi is the parser. r8 to r9 is the input from the text on, and r10 where it
   ends. A branch for each of the first units foretells the end of a short text,
   for which what follows would wait after a comparison of eight. */
.globl NAME(string)
NAME(string):
  mov 16(%rdi), %r8
  mov 24(%rdi), %r9
  mov %r8, %r10
  lea 16(%r8), %r11
  cmp %r9, %r11
  cmova %r9, %r11
.p2align 4
1:
  cmp %r11, %r10
  je 2f
  movzbl (%r10), %eax
  cmp $'"', %al
  je 3f
  cmp $'\\', %al
  je 7f
  cmp $31, %al
  jbe 7f
  inc %r10
  jmp 1b
2:
  cmp %r9, %r10
  je .Loutside
  mov %r9, %r11
  SPECIALS
6:
  lea 8(%r10), %rcx
  cmp %r9, %rcx
  ja 1b
  movq (%r10), %xmm0
  SPECIAL
  test %eax, %eax
  jne 9f
  mov %rcx, %r10
  jmp 6b
9:
  bsf %eax, %eax
  add %rax, %r10
  jmp 1b
3:
/* The words of the text go to the heap, whose memory is taken in words. */
  mov (%rdi), %rax
  mov %r10, %rdx
  sub %r8, %rdx
  lea 23(%rdx), %rcx
  and $-8, %rcx
  mov 8(%rdi), %rsi
  sub %rax, %rsi
  cmp %rcx, %rsi
  jb .Lexhausted
  lea 16(%rax), %r11
  mov %rdx, (%rax)
  mov %r11, 8(%rax)
  lea (%rax,%rcx), %rsi
  mov %rsi, (%rdi)
  inc %r10
  mov %r10, 16(%rdi)
  sub $16, %rcx
  sub %r8, %r9
  cmp %rcx, %r9
  jb 5f
4:
  sub $8, %rcx
  jl 8f
  mov (%r8,%rcx), %rdx
  mov %rdx, (%r11,%rcx)
  jmp 4b
5:
  dec %rdx
  js 8f
  movzbl (%r8,%rdx), %ecx
  mov %cl, (%r11,%rdx)
  jmp 5b
7:
  cmp $'\\', %al
  jne .Loutside
  jmp escaped_string
8:
  ret
.Loutside:
  jmp outside
.Lexhausted:
  jmp exhausted
/* rdi is the output and rsi the text. rdx and r8 are the length and the units,
   r9 the length of the output and r10 where the units go. */
.p2align 4
.globl NAME(quote)
NAME(quote):
  mov (%rsi), %rdx
  mov 8(%rsi), %r8
  mov 16(%rdi), %r9
  lea 10(%r9,%rdx), %rax
  cmp 24(%rdi), %rax
  ja quote_escaped
  SPECIALS
  mov 8(%rdi), %r10
  add %r9, %r10
  movb $'"', (%r10)
  inc %r10
  mov %rdx, %r11
  sub $8, %r11
  jb 3f
/* The last eight units of a length that is no multiple are read again. */
  xor %ecx, %ecx
1:
  movq (%r8,%rcx), %xmm0
  SPECIAL
  test %eax, %eax
  jne quote_escaped
  movq %xmm0, (%r10,%rcx)
  cmp %r11, %rcx
  je 5f
  add $8, %rcx
  cmp %r11, %rcx
  cmova %r11, %rcx
  jmp 1b
/* Fewer than eight are put together in one word, with spaces after them. */
3:
  movabs $0x2020202020202020, %rax
  lea (,%rdx,8), %ecx
  shl %cl, %rax
  cmp $4, %edx
  jb 4f
  mov (%r8), %r11d
  or %r11, %rax
  mov -4(%r8,%rdx), %r11d
  sub $32, %ecx
  shl %cl, %r11
  or %r11, %rax
  jmp 2f
4:
  test %edx, %edx
  je 2f
  movzbl (%r8), %r11d
  or %r11, %rax
  movzbl -1(%r8,%rdx), %r11d
  sub $8, %ecx
  shl %cl, %r11
  or %r11, %rax
  mov %edx, %ecx
  shr $1, %ecx
  movzbl (%r8,%rcx), %r11d
  shl $3, %ecx
  shl %cl, %r11
  or %r11, %rax
2:
  movq %rax, %xmm0
  SPECIAL
  test %eax, %eax
  jne quote_escaped
  movq %xmm0, (%r10)
5:
  movb $'"', (%r10,%rdx)
  lea 2(%r9,%rdx), %rax
  mov %rax, 16(%rdi)
  ret
```
