# JSON values

A document has 100 records with a number, a name, two tags, a price and a truth
value. The programs [decode](../../std/lib/convert/json.dart#L120-L157) it
(`decode`), decode it with [a function that sees each
value](../../std/lib/convert/json.dart#L120-L157) and counts it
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

At [afe8340f9](https://github.com/medz/dartc/commit/afe8340f9) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `decode 5000` | 745 M | 263 M | 2.83 | 196 ms | 55.0 ms | 3.57 |
| `reviver 5000` | 740 M | 265 M | 2.79 | 196 ms | 55.4 ms | 3.53 |
| `encode 5000` | 666 M | 199 M | 3.35 | 187 ms | 65.3 ms | 2.87 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 3.2 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 53,052 / 6,564 | 54,384 / 6,944 | 57,920 / 7,221 |
| File | 98,889 / 34,576 | 95,888 / 71,768 | 97,960 / 20,984 |

Every character is read by a call that tells the two widths of text apart, and
every value is allocated and its type is tested when it is read. The C knows the
width and keeps a tagged record.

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
static const Text *string(Parser *p) {
  const char *start = p->at, *end = start;
  bool escaped = false;
  while (end < p->end && *end != '"') {
    if ((unsigned char)*end < 32) outside();
    if (*end == '\\') {
      escaped = true;
      end++;
    }
    end++;
  }
  if (end >= p->end) outside();
  Text *text = take(&p->heap, sizeof(Text));
  char *to = take(&p->heap, (end - start + 7) & ~7);
  *text = (Text){end - start, to};
  p->at = end + 1;
  if (!escaped) {
    memcpy(to, start, end - start);
    return text;
  }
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
static void quote(Output *to, const Text *text) {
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
