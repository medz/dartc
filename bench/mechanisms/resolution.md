# References to a URI and the current directory

[`Uri.base`](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/uri.dart#L111-L118) reads the current
directory each time (`base`). [`resolve`](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/uri.dart#L800-L808)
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

At [ae05fbe37](https://github.com/medz/dartc/commit/ae05fbe37) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `base 500000` | 17898 M | 18052 M | 0.99 | 136 ms | 105 ms | 1.30 |
| `resolve 4000000` | 788 M | 707 M | 1.11 | 212 ms | 195 ms | 1.09 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.2 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 39,688 / 2,416 | 40,656 / 3,452 | 42,480 / 3,701 |
| File | 82,505 / 34,464 | 60,304 / 71,424 | 61,176 / 16,736 |

A reference in its normal form becomes a `Uri` with the places of its parts, and
its text follows the start of the base. Three of the 16 have segments of dots to
take out first, which gives their path a text of its own. The C knows no normal
form and does not check which characters a part can have.

On Linux the directory is short, and `base` pays for the text of the directory,
the one with a slash at its end and the `Uri`, where the C has one text.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `base 500000` | 19230 M | 19283 M | 1.00 | 110 ms | 109 ms | 0.99 |
| `resolve 4000000` | 711 M | 531 M | 0.75 | 202 ms | 115 ms | 0.57 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 2,416 / 2,456 | 3,452 / 2,972 | 3,701 / 2,821 |
| File | 34,456 / 34,328 | 71,432 / 71,552 | 16,744 / 16,648 |

The assembly replaces `resolve`. It finds the end of a part with a set of bits
instead of `strchr`, copies [short parts](texts.h) in place and takes the dots
out while it copies. `base` is the kernel: `getcwd` opens and asks for each
directory on macOS, and 5.07 of 5.33 seconds are system time. The other 5% are
one search in a set for each unit of the path and the allocator, and the
assembly shares them.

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
HOT Text *resolve(const Uri *base, Slice reference) {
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

## AArch64

```asm arm64.S
#include "texts.h"
/* The parts of the result, each with where it starts and its length, and the
   path without its dots are on the stack. x19 is the base, x20 where the
   reference goes on, x21 its end, and x22 has the bit 1 for a scheme of its own and 2 for an
   authority. */
#define SCHEME 0
#define AUTHORITY 16
#define PATH 32
#define QUERY 48
#define FRAGMENT 64
#define PARTS 48
#define MERGED 128
/* Moves x0 to the first unit before x1 whose bit is set in x2. Those are all
   below 64. */
1:
  add x0, x0, #1
Luntil:
  cmp x0, x1
  b.eq 2f
  ldrb w9, [x0]
  lsr x10, x2, x9
  cmp w9, #64
  b.hs 1b
  tbz x10, #0, 1b
2:
  ret
.globl NAME(resolve)
NAME(resolve):
  stp x29, x30, [sp, #-384]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  stp x21, x22, [sp, #32]
  mov x19, x0
  mov x20, x1
  add x21, x1, x2
  ldp q0, q1, [x19]
  stp q0, q1, [sp, #PARTS]
  movi v0.2d, #0
  stp q0, q0, [sp, #PARTS + QUERY]
  mov x22, #0
  mov x0, x20
  mov x1, x21
  mov x2, #0x800800000000
  movk x2, #0x8400, lsl #48
  bl Luntil
  cmp x0, x21
  b.eq 1f
  ldrb w9, [x0]
  cmp w9, #':'
  b.ne 1f
  sub x9, x0, x20
  stp x20, x9, [sp, #PARTS + SCHEME]
  stp xzr, xzr, [sp, #PARTS + AUTHORITY]
  mov x22, #1
  add x20, x0, #1
1:
  sub x9, x21, x20
  cmp x9, #2
  b.lt 2f
  ldrh w9, [x20]
  mov w10, #0x2f2f
  cmp w9, w10
  b.ne 2f
  add x20, x20, #2
  mov x0, x20
  mov x2, #0x800800000000
  movk x2, #0x8000, lsl #48
  bl Luntil
  sub x9, x0, x20
  stp x20, x9, [sp, #PARTS + AUTHORITY]
  mov x20, x0
  orr x22, x22, #2
2:
  mov x0, x20
  mov x2, #0x800000000
  movk x2, #0x8000, lsl #48
  bl Luntil
  mov x11, x20
  sub x12, x0, x20
  stp x11, x12, [sp, #PARTS + PATH]
  mov x20, x0
  cmp x0, x21
  b.eq 3f
  ldrb w9, [x0]
  cmp w9, #'?'
  b.ne 4f
  add x20, x20, #1
  mov x0, x20
  mov x2, #0x800000000
  bl Luntil
  sub x9, x0, x20
  stp x20, x9, [sp, #PARTS + QUERY]
  cmp x0, x21
  b.eq 3f
4:
  add x9, x0, #1
  sub x10, x21, x9
  stp x9, x10, [sp, #PARTS + FRAGMENT]
3:
  cbnz x12, 5f
  cbnz x22, Lwrite
  ldr q0, [x19, #PATH]
  str q0, [sp, #PARTS + PATH]
  ldr x9, [sp, #PARTS + QUERY]
  cbnz x9, Lwrite
  ldr q0, [x19, #QUERY]
  str q0, [sp, #PARTS + QUERY]
  b Lwrite
5:
  /* A path that does not begin with a slash follows the last slash of the
     base, if the reference has no scheme. */
  mov x2, #0
  ldrb w9, [x11]
  cmp w9, #'/'
  b.eq 7f
  tbnz x22, #0, Lwrite
  ldp x1, x2, [x19, #PATH]
6:
  cbz x2, 7f
  add x9, x1, x2
  ldurb w9, [x9, #-1]
  cmp w9, #'/'
  b.eq 7f
  sub x2, x2, #1
  b 6b
7:
  add x20, x2, x12
  cmp x20, #256
  b.hi Lexhausted
  add x0, sp, #MERGED
  bl Lcopy
  ldp x1, x2, [sp, #PARTS + PATH]
  bl Lcopy
  /* Takes the dots out in place: x0 reads, x1 is the end, x2 the start and
     x3 writes. */
  mov x1, x0
  add x2, sp, #MERGED
  mov x0, x2
  mov x3, x2
Lsegment:
  cmp x0, x1
  b.eq Lpath
  ldrb w9, [x0], #1
  cmp x0, x1
  b.eq 2f
  ldrb w10, [x0]
  cmp w10, #'.'
  b.eq 3f
1:
  strb w9, [x3], #1
  cmp w10, #'/'
  b.eq Lsegment
  mov w9, w10
  add x0, x0, #1
  cmp x0, x1
  b.eq 2f
  ldrb w10, [x0]
  b 1b
2:
  strb w9, [x3], #1
  b Lpath
3:
  add x11, x0, #1
  cmp x11, x1
  b.eq 5f
  ldrb w12, [x11]
  cmp w12, #'/'
  b.eq 5f
  cmp w12, #'.'
  b.ne 1b
  add x11, x11, #1
  cmp x11, x1
  b.eq 4f
  ldrb w12, [x11]
  cmp w12, #'/'
  b.ne 1b
4:
  cmp x3, x2
  b.eq 5f
  ldrb w12, [x3, #-1]!
  cmp w12, #'/'
  b.ne 4b
5:
  mov x0, x11
  cmp x0, x1
  b.ne Lsegment
  mov w9, #'/'
  strb w9, [x3], #1
Lpath:
  sub x3, x3, x2
  stp x2, x3, [sp, #PARTS + PATH]
Lwrite:
  ldp x9, x10, [sp, #PARTS + SCHEME]
  cmp x9, #0
  cinc x20, x10, ne
  ldp x9, x10, [sp, #PARTS + AUTHORITY]
  add x20, x20, x10
  add x11, x20, #2
  cmp x9, #0
  csel x20, x11, x20, ne
  ldr x10, [sp, #PARTS + PATH + 8]
  add x20, x20, x10
  ldp x9, x10, [sp, #PARTS + QUERY]
  add x20, x20, x10
  cmp x9, #0
  cinc x20, x20, ne
  ldp x9, x10, [sp, #PARTS + FRAGMENT]
  add x20, x20, x10
  cmp x9, #0
  cinc x20, x20, ne
  add x0, x20, #8
  bl NAME(malloc)
  cbz x0, Lexhausted
  mov x19, x0
  str x20, [x0], #8
  ldp x1, x2, [sp, #PARTS + SCHEME]
  cbz x1, 1f
  bl Lcopy
  mov w9, #':'
  strb w9, [x0], #1
1:
  ldp x1, x2, [sp, #PARTS + AUTHORITY]
  cbz x1, 2f
  mov w9, #0x2f2f
  strh w9, [x0], #2
  bl Lcopy
2:
  ldp x1, x2, [sp, #PARTS + PATH]
  bl Lcopy
  ldp x1, x2, [sp, #PARTS + QUERY]
  cbz x1, 3f
  mov w9, #'?'
  strb w9, [x0], #1
  bl Lcopy
3:
  ldp x1, x2, [sp, #PARTS + FRAGMENT]
  cbz x1, 4f
  mov w9, #'#'
  strb w9, [x0], #1
  bl Lcopy
4:
  mov x0, x19
  ldp x21, x22, [sp, #32]
  ldp x19, x20, [sp, #16]
  ldp x29, x30, [sp], #384
  ret
Lexhausted:
  bl NAME(exhausted)
```

## System V AMD64

```asm x64.S
#include "texts.h"
/* The parts of the result, each with where it starts and its length, and the
   path without its dots are on the stack. rbx is the base, r12 where the
   reference goes on, rsi its end, and r13d has the bit 1 for a scheme of its own and 2
   for an authority. */
#define SCHEME 0
#define AUTHORITY 16
#define PATH 32
#define QUERY 48
#define FRAGMENT 64
#define MERGED 80
/* Moves rdi to the first unit before rsi whose bit is set in rdx. Those are
   all below 64. */
1:
  inc %rdi
.Luntil:
  cmp %rsi, %rdi
  je 2f
  movzbl (%rdi), %eax
  cmp $64, %eax
  jae 1b
  bt %rax, %rdx
  jnc 1b
2:
  ret
.globl resolve
.hidden resolve
resolve:
  push %rbx
  push %r12
  push %r13
  sub $336, %rsp
  mov %rdi, %rbx
  mov %rsi, %r12
  add %rdx, %rsi
  movups (%rbx), %xmm0
  movups AUTHORITY(%rbx), %xmm1
  movups %xmm0, (%rsp)
  movups %xmm1, AUTHORITY(%rsp)
  pxor %xmm0, %xmm0
  movups %xmm0, QUERY(%rsp)
  movups %xmm0, FRAGMENT(%rsp)
  xor %r13d, %r13d
  mov %r12, %rdi
  movabs $0x8400800800000000, %rdx
  call .Luntil
  cmp %rsi, %rdi
  je 1f
  cmpb $':', (%rdi)
  jne 1f
  mov %r12, (%rsp)
  mov %rdi, %rax
  sub %r12, %rax
  mov %rax, 8(%rsp)
  movups %xmm0, AUTHORITY(%rsp)
  mov $1, %r13d
  lea 1(%rdi), %r12
1:
  mov %rsi, %rax
  sub %r12, %rax
  cmp $2, %rax
  jl 2f
  cmpw $0x2f2f, (%r12)
  jne 2f
  add $2, %r12
  mov %r12, %rdi
  movabs $0x8000800800000000, %rdx
  call .Luntil
  mov %r12, AUTHORITY(%rsp)
  mov %rdi, %rax
  sub %r12, %rax
  mov %rax, AUTHORITY + 8(%rsp)
  mov %rdi, %r12
  or $2, %r13d
2:
  mov %r12, %rdi
  movabs $0x8000000800000000, %rdx
  call .Luntil
  mov %rdi, %rcx
  sub %r12, %rcx
  mov %r12, PATH(%rsp)
  mov %rcx, PATH + 8(%rsp)
  cmp %rsi, %rdi
  je 3f
  cmpb $'?', (%rdi)
  jne 4f
  inc %rdi
  mov %rdi, %r8
  movabs $0x800000000, %rdx
  call .Luntil
  mov %r8, QUERY(%rsp)
  mov %rdi, %rax
  sub %r8, %rax
  mov %rax, QUERY + 8(%rsp)
  cmp %rsi, %rdi
  je 3f
4:
  inc %rdi
  mov %rdi, FRAGMENT(%rsp)
  sub %rdi, %rsi
  mov %rsi, FRAGMENT + 8(%rsp)
3:
  test %rcx, %rcx
  jne 5f
  test %r13d, %r13d
  jne .Lwrite
  movups PATH(%rbx), %xmm0
  movups %xmm0, PATH(%rsp)
  cmpq $0, QUERY(%rsp)
  jne .Lwrite
  movups QUERY(%rbx), %xmm0
  movups %xmm0, QUERY(%rsp)
  jmp .Lwrite
5:
  /* A path that does not begin with a slash follows the last slash of the
     base, if the reference has no scheme. */
  xor %edx, %edx
  cmpb $'/', (%r12)
  je 7f
  test $1, %r13d
  jne .Lwrite
  mov PATH(%rbx), %rsi
  mov PATH + 8(%rbx), %rdx
6:
  test %rdx, %rdx
  je 7f
  cmpb $'/', -1(%rsi,%rdx)
  je 7f
  dec %rdx
  jmp 6b
7:
  add %rdx, %rcx
  cmp $256, %rcx
  ja .Lexhausted
  lea MERGED(%rsp), %rdi
  call .Lcopy
  mov PATH(%rsp), %rsi
  mov PATH + 8(%rsp), %rdx
  call .Lcopy
  /* Takes the dots out in place: rsi reads, rdi is the end, rdx the start and
     rcx writes. */
  lea MERGED(%rsp), %rdx
  mov %rdx, %rsi
  mov %rdx, %rcx
.Lsegment:
  cmp %rdi, %rsi
  je .Lpath
  movzbl (%rsi), %eax
  inc %rsi
  cmp %rdi, %rsi
  je 2f
  movzbl (%rsi), %r8d
  cmp $'.', %r8b
  je 3f
1:
  mov %al, (%rcx)
  inc %rcx
  cmp $'/', %r8b
  je .Lsegment
  mov %r8d, %eax
  inc %rsi
  cmp %rdi, %rsi
  je 2f
  movzbl (%rsi), %r8d
  jmp 1b
2:
  mov %al, (%rcx)
  inc %rcx
  jmp .Lpath
3:
  lea 1(%rsi), %r9
  cmp %rdi, %r9
  je 5f
  cmpb $'/', (%r9)
  je 5f
  cmpb $'.', (%r9)
  jne 1b
  inc %r9
  cmp %rdi, %r9
  je 4f
  cmpb $'/', (%r9)
  jne 1b
4:
  cmp %rdx, %rcx
  je 5f
  dec %rcx
  cmpb $'/', (%rcx)
  jne 4b
5:
  mov %r9, %rsi
  cmp %rdi, %rsi
  jne .Lsegment
  movb $'/', (%rcx)
  inc %rcx
.Lpath:
  sub %rdx, %rcx
  mov %rdx, PATH(%rsp)
  mov %rcx, PATH + 8(%rsp)
.Lwrite:
  xor %eax, %eax
  cmpq $1, SCHEME(%rsp)
  sbb $-1, %rax
  cmpq $1, AUTHORITY(%rsp)
  sbb $-1, %rax
  cmpq $1, AUTHORITY(%rsp)
  sbb $-1, %rax
  cmpq $1, QUERY(%rsp)
  sbb $-1, %rax
  cmpq $1, FRAGMENT(%rsp)
  sbb $-1, %rax
  add SCHEME + 8(%rsp), %rax
  add AUTHORITY + 8(%rsp), %rax
  add PATH + 8(%rsp), %rax
  add QUERY + 8(%rsp), %rax
  add FRAGMENT + 8(%rsp), %rax
  mov %rax, %r12
  lea 8(%rax), %rdi
  call malloc@PLT
  test %rax, %rax
  je .Lexhausted
  mov %rax, %rbx
  mov %r12, (%rax)
  lea 8(%rax), %rdi
  mov SCHEME(%rsp), %rsi
  test %rsi, %rsi
  je 1f
  mov SCHEME + 8(%rsp), %rdx
  call .Lcopy
  movb $':', (%rdi)
  inc %rdi
1:
  mov AUTHORITY(%rsp), %rsi
  test %rsi, %rsi
  je 2f
  movw $0x2f2f, (%rdi)
  add $2, %rdi
  mov AUTHORITY + 8(%rsp), %rdx
  call .Lcopy
2:
  mov PATH(%rsp), %rsi
  mov PATH + 8(%rsp), %rdx
  call .Lcopy
  mov QUERY(%rsp), %rsi
  test %rsi, %rsi
  je 3f
  movb $'?', (%rdi)
  inc %rdi
  mov QUERY + 8(%rsp), %rdx
  call .Lcopy
3:
  mov FRAGMENT(%rsp), %rsi
  test %rsi, %rsi
  je 4f
  movb $'#', (%rdi)
  inc %rdi
  mov FRAGMENT + 8(%rsp), %rdx
  call .Lcopy
4:
  mov %rbx, %rax
  add $336, %rsp
  pop %r13
  pop %r12
  pop %rbx
  ret
.Lexhausted:
  call exhausted
```
