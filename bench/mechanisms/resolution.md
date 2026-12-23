# References to a URI and the current directory

[`Uri.base`](../../std/lib/core/uri.dart#L111-L118) reads the current
directory each time (`base`). [`resolve`](../../std/lib/core/uri.dart#L800-L808)
takes 16 references of [RFC 3986, section
5.4](https://www.rfc-editor.org/rfc/rfc3986#section-5.4) in turn against
`http://a/b/c/d;p?q` (`resolve`), and the length of each result is added up. The
table of the RFC gives the results, 220 characters in all.

The answer of `base` counts the results that begin with the scheme and end with a
slash.

The C reads the directory, escapes what [a path may not
hold](https://www.rfc-editor.org/rfc/rfc3986#section-3.3) and follows section
5.2 for a reference. Texts come from `malloc`, and the parts of a URI are slices of
its text.

## Native measurements

At [afe8340f9](https://github.com/medz/dartc/commit/afe8340f9) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `base 500000` | 18291 M | 16980 M | 1.08 | 171 ms | 106 ms | 1.62 |
| `resolve 4000000` | 4077 M | 701 M | 5.82 | 1125 ms | 198 ms | 5.68 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.2 / 1.5 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 43,804 / 2,416 | 44,736 / 3,452 | 45,680 / 3,701 |
| File | 82,505 / 34,448 | 67,472 / 71,424 | 67,184 / 16,736 |

Each reference becomes a `Uri` whose parts are texts of their own, checked and
brought to the normal form. The C joins the path in one buffer.

## Program and expected output

```dart program.dart
// Arguments: base 500000
// Arguments: resolve 4000000

const references = [
  'g:h', 'g', './g', 'g/', '/g', '//g', '?y', 'g?y', //
  '#s', 'g#s', 'g?y#s', ';x', '', '..', '../../g', 'g;x=1/../y',
];

void main(List<String> args) {
  final n = int.parse(args[1]);
  final uri = Uri.parse('http://a/b/c/d;p?q');
  var total = 0;
  for (var i = 0; i < n; i++) {
    if (args[0] == 'base') {
      final text = Uri.base.toString();
      if (text.startsWith('file:') && text.endsWith('/')) total++;
    } else {
      total += uri.resolve(references[i & 15]).toString().length;
    }
  }
  print(total);
}
```

```text stdout.base
500000
```

```text stdout.resolve
55000000
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t run_base(int64_t), run_resolve(int64_t);
int main(int argc, char **argv) {
  int64_t n = input(argv[2]);
  printf("%lld\n", (long long)(argv[1][0] == 'b' ? run_base(n) : run_resolve(n)));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#ifndef PATH_MAX
#define PATH_MAX 4096
#endif
typedef struct Slice { const char *start; int64_t length; } Slice;
typedef struct Text { int64_t length; char units[]; } Text;
static Text *new_text(int64_t length) {
  Text *text = malloc(sizeof(Text) + length);
  if (!text) exhausted();
  text->length = length;
  return text;
}
static char *append(char *to, Slice part) {
  memcpy(to, part.start, part.length);
  return to + part.length;
}
/* What stands for itself in a path. */
static bool plain(unsigned char unit) {
  return (unit >= '0' && unit <= '9') ||
      ((unit | 32) >= 'a' && (unit | 32) <= 'z') ||
      (unit != 0 && strchr("-._~!$&'()*+,;=:@/", unit));
}
static __attribute__((noinline)) Text *base(void) {
  char path[PATH_MAX];
  if (!getcwd(path, sizeof path)) outside();
  int64_t length = strlen(path), escaped = 0;
  for (int64_t i = 0; i < length; i++) escaped += !plain(path[i]);
  bool closed = path[length - 1] == '/';
  Text *text = new_text(7 + length + 2 * escaped + !closed);
  char *to = append(text->units, (Slice){"file://", 7});
  for (int64_t i = 0; i < length; i++) {
    unsigned char unit = path[i];
    if (plain(unit)) {
      *to++ = unit;
      continue;
    }
    *to++ = '%';
    *to++ = "0123456789ABCDEF"[unit >> 4];
    *to++ = "0123456789ABCDEF"[unit & 15];
  }
  if (!closed) *to = '/';
  return text;
}
/* A part that is missing has no start. */
typedef struct Uri { Slice scheme, authority, path, query, fragment; } Uri;
static int64_t until(const char *text, int64_t length, const char *ends) {
  int64_t i = 0;
  while (i < length && !strchr(ends, text[i])) i++;
  return i;
}
static Uri parse(Slice text) {
  Uri uri = {0};
  const char *at = text.start, *end = at + text.length;
  int64_t length = until(at, end - at, ":/?#");
  if (at + length < end && at[length] == ':') {
    uri.scheme = (Slice){at, length};
    at += length + 1;
  }
  if (end - at >= 2 && at[0] == '/' && at[1] == '/') {
    at += 2;
    uri.authority = (Slice){at, until(at, end - at, "/?#")};
    at += uri.authority.length;
  }
  uri.path = (Slice){at, until(at, end - at, "?#")};
  at += uri.path.length;
  if (at < end && *at == '?') {
    at++;
    uri.query = (Slice){at, until(at, end - at, "#")};
    at += uri.query.length;
  }
  if (at < end) uri.fragment = (Slice){at + 1, end - at - 1};
  return uri;
}
/* Section 5.2.4 for a path that begins with a slash, in place. */
static int64_t without_dots(char *path, int64_t length) {
  int64_t to = 0;
  for (int64_t at = 0; at < length;) {
    int64_t next = at + 1 + until(path + at + 1, length - at - 1, "/");
    int64_t count = next - at;
    bool one = count == 2 && path[at + 1] == '.';
    bool two = count == 3 && path[at + 1] == '.' && path[at + 2] == '.';
    if (two) while (to > 0 && path[--to] != '/') {}
    if (!one && !two) {
      memmove(path + to, path + at, count);
      to += count;
    } else if (next == length) {
      path[to++] = '/';
    }
    at = next;
  }
  return to;
}
static __attribute__((noinline)) Text *resolve(const Uri *base, Slice reference) {
  Uri uri = parse(reference), result = uri;
  char merged[256];
  if (!uri.scheme.start) {
    result.scheme = base->scheme;
    if (!uri.authority.start) {
      result.authority = base->authority;
      if (uri.path.length == 0) {
        result.path = base->path;
        if (!uri.query.start) result.query = base->query;
      }
    }
  }
  if (uri.path.length > 0 && (*uri.path.start == '/' || !uri.scheme.start)) {
    int64_t kept = 0;
    if (*uri.path.start != '/') {
      kept = base->path.length;
      while (kept > 0 && base->path.start[kept - 1] != '/') kept--;
    }
    if (kept + uri.path.length > (int64_t)sizeof merged) exhausted();
    char *to = append(merged, (Slice){base->path.start, kept});
    append(to, uri.path);
    result.path = (Slice){merged, without_dots(merged, kept + uri.path.length)};
  }
  Text *text = new_text(
      (result.scheme.start ? result.scheme.length + 1 : 0) +
      (result.authority.start ? result.authority.length + 2 : 0) +
      result.path.length + (result.query.start ? result.query.length + 1 : 0) +
      (result.fragment.start ? result.fragment.length + 1 : 0));
  char *to = text->units;
  if (result.scheme.start) {
    to = append(to, result.scheme);
    *to++ = ':';
  }
  if (result.authority.start) {
    to = append(to, (Slice){"//", 2});
    to = append(to, result.authority);
  }
  to = append(to, result.path);
  if (result.query.start) {
    *to++ = '?';
    to = append(to, result.query);
  }
  if (result.fragment.start) {
    *to++ = '#';
    append(to, result.fragment);
  }
  return text;
}
int64_t run_base(int64_t n) {
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++) {
    Text *text = base();
    total += memcmp(text->units, "file:", 5) == 0 &&
        text->units[text->length - 1] == '/';
    free(text);
  }
  return total;
}
#define SLICE(text) {text, sizeof(text) - 1}
int64_t run_resolve(int64_t n) {
  static const Slice references[] = {
      SLICE("g:h"), SLICE("g"), SLICE("./g"), SLICE("g/"),
      SLICE("/g"), SLICE("//g"), SLICE("?y"), SLICE("g?y"),
      SLICE("#s"), SLICE("g#s"), SLICE("g?y#s"), SLICE(";x"),
      SLICE(""), SLICE(".."), SLICE("../../g"), SLICE("g;x=1/../y")};
  Uri uri = parse((Slice)SLICE("http://a/b/c/d;p?q"));
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++) {
    Text *text = resolve(&uri, references[i & 15]);
    total += text->length;
    free(text);
  }
  return total;
}
```
