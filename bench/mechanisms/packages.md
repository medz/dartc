# Packages of a configuration

[`resolvePackageUriSync`](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/isolate/isolate.dart#L380-L404) finds a
library of the last of ten packages (`found`), one of a package that is not there
(`absent`), and one without a configuration (`none`). With one, the program
writes it and starts itself again with its name in the environment, and so does
the C.

The library is in `lib/` of its package, beside the directory of the
configuration. Each lookup with the right answer adds one.

The configuration of an isolate stays the same. So the C reads the environment
and the file once and checks the syntax of all of it. Each lookup looks for the
name among the packages, and joins the URI of the configuration, the root of the
package and its `lib/`. The names in the configuration need no escapes.

## Native measurements

At [fc77b9deb](https://github.com/medz/dartc/commit/fc77b9deb) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `found 1000000` | 471 M | 324 M | 1.46 | 97 ms | 80 ms | 1.21 |
| `absent 3000000` | 123 M | 83.1 M | 1.48 | 28 ms | 15 ms | 1.91 |
| `none 5000000` | 110 M | 75.0 M | 1.47 | 25 ms | 19 ms | 1.37 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.4 / 1.5 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 139,964 / 3,716 | 137,216 / 9,036 | 141,760 / 9,053 |
| File | 246,697 / 35,248 | 259,232 / 72,568 | 259,008 / 26,008 |

For the cycles of `found` and `absent` the configuration is already in the
environment, since those of a child are not counted. dartc puts the rest of the
path after the text of the library and checks that this is a URI, one character
after the other. The C joins four known parts without a check. In `absent` both
only look at the length of the name. dartc keeps the packages by it, so the time
does not grow with their number, but it calls `indexOf` for the slash. In `none`
both find an empty table. There dartc compares the scheme and the text of null.
It also saves the registers of the code that reads the configuration, which only
the first lookup runs.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `found 1000000` | 319 M | 203 M | 0.64 | 81.9 ms | 38.6 ms | 0.47 |
| `absent 3000000` | 85.7 M | 67.0 M | 0.78 | 16.1 ms | 18.1 ms | 1.12 |
| `none 5000000` | 76.4 M | 71.4 M | 0.94 | 20.2 ms | 18.7 ms | 0.93 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 3,716 / 3,660 | 9,004 / 8,316 | 9,053 / 8,093 |
| File | 35,256 / 35,208 | 72,608 / 72,560 | 26,008 / 25,824 |

The assembly replaces the search for the package and the joining of its URI. It
compares names and copies segments without calls. `absent` only compares the
lengths of ten names, for which GCC has a copy of the test for each.

The C of both tables was measured again when the assembly was written.

## Program and expected output

```dart program.dart
// Arguments: found 1000000
// Arguments: absent 3000000
// Arguments: none 5000000

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

const variable = 'DARTC_PACKAGE_CONFIG';

/// Gives this program a configuration with ten packages.
void restart(List<String> args) {
  final directory = Directory.systemTemp.createTempSync('packages');
  final config = File('${directory.path}/package_config.json')
    ..writeAsStringSync(
      jsonEncode({
        'configVersion': 2,
        'packages': [
          for (var i = 0; i < 10; i++)
            {
              'name': 'package$i',
              'rootUri': '../package$i',
              'packageUri': 'lib/',
              'languageVersion': '3.14',
            },
        ],
      }),
    );
  final result = Process.runSync(
    Platform.resolvedExecutable,
    args,
    environment: {variable: config.path},
  );
  directory.deleteSync(recursive: true);
  stdout.write(result.stdout);
}

void main(List<String> args) {
  final kind = args[0], n = int.parse(args[1]);
  final config = Platform.environment[variable];
  if (kind != 'none' && config == null) {
    restart(args);
    return;
  }
  final name = kind == 'absent' ? 'other' : 'package9';
  final uri = Uri.parse('package:$name/src/library.dart');
  final expected = kind == 'found'
      ? '${Uri.file(config!).resolve('../package9/lib/src/library.dart')}'
      : 'null';
  var total = 0;
  for (var i = 0; i < n; i++) {
    if ('${Isolate.resolvePackageUriSync(uri)}' == expected) total++;
  }
  print(total);
}
```

```text stdout.found
1000000
```

```text stdout.absent
3000000
```

```text stdout.none
5000000
```

## Common native caller

```c caller.c
#include "caller.h"
#include <limits.h>
#include <sys/wait.h>
#include <unistd.h>
extern int64_t run(const char *, const char *, const char *, int64_t);
static const char variable[] = "DARTC_PACKAGE_CONFIG";
static int restart(char **argv) {
  const char *parent = getenv("TMPDIR");
  char directory[PATH_MAX], file[PATH_MAX + 32];
  int status;
  if (!parent) parent = "/tmp";
  snprintf(directory, sizeof directory, "%s%spackagesXXXXXX", parent,
           parent[strlen(parent) - 1] == '/' ? "" : "/");
  if (!mkdtemp(directory)) return 1;
  snprintf(file, sizeof file, "%s/package_config.json", directory);
  FILE *to = fopen(file, "w");
  if (!to) return 1;
  fputs("{\"configVersion\":2,\"packages\":[", to);
  for (int i = 0; i < 10; i++)
    fprintf(to, "%s{\"name\":\"package%d\",\"rootUri\":\"../package%d\","
        "\"packageUri\":\"lib/\",\"languageVersion\":\"3.14\"}", i ? "," : "", i, i);
  fputs("]}", to);
  if (fclose(to) || setenv(variable, file, 1)) return 1;
  pid_t child = fork();
  if (child == 0) _exit(execv(argv[0], argv));
  if (child < 0 || waitpid(child, &status, 0) < 0) return 1;
  return unlink(file) || rmdir(directory) || status;
}
int main(int argc, char **argv) {
  const char *config = getenv(variable);
  char expected[PATH_MAX + 64];
  bool found = argv[1][0] == 'f';
  if (argv[1][0] != 'n' && !config) return restart(argv);
  if (found) {
    int length = strrchr(config, '/') - config;
    while (config[length - 1] != '/') length--;
    snprintf(expected, sizeof expected,
             "file://%.*spackage9/lib/src/library.dart", length, config);
  }
  printf("%lld\n", (long long)run(argv[1][0] == 'a' ? "other" : "package9",
                                  "src/library.dart", found ? expected : NULL,
                                  input(argv[2])));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
typedef struct Slice { const char *start; int64_t length; } Slice;
typedef struct Package { Slice name, root, library; } Package;
enum { PACKAGES = 16 };
typedef struct Parser {
  const char *at;
  Slice name, root, library;
  Package packages[PACKAGES];
  int64_t count;
} Parser;
static char next(Parser *p) {
  while (*p->at == ' ' || *p->at == '\n' || *p->at == '\r' || *p->at == '\t')
    p->at++;
  return *p->at;
}
static bool accept(Parser *p, char unit) {
  if (next(p) != unit) return false;
  p->at++;
  return true;
}
static void expect(Parser *p, char unit) {
  if (!accept(p, unit)) outside();
}
static Slice string(Parser *p) {
  expect(p, '"');
  const char *start = p->at;
  for (; *p->at != '"'; p->at++) {
    if ((unsigned char)*p->at < 32) outside();
    if (*p->at == '\\' && !strchr("\"\\/bfnrtu", *++p->at)) outside();
  }
  return (Slice){start, p->at++ - start};
}
static bool is(Slice text, const char *other) {
  return (int64_t)strlen(other) == text.length &&
      memcmp(text.start, other, text.length) == 0;
}
static void word(Parser *p, const char *word) {
  size_t length = strlen(word);
  if (strncmp(p->at, word, length)) outside();
  p->at += length;
}
enum { DEPTH = 64 };
/* Checks a value. The record of a package leaves its strings in `p`. */
static void value(Parser *p, int depth) {
  if (depth == DEPTH) exhausted();
  switch (next(p)) {
    case '"': string(p); break;
    case 't': word(p, "true"); break;
    case 'f': word(p, "false"); break;
    case 'n': word(p, "null"); break;
    case '[':
      p->at++;
      if (accept(p, ']')) break;
      do {
        Slice empty = {0};
        if (depth == 1) p->name = p->root = p->library = empty;
        value(p, depth + 1);
        if (depth == 1 && p->name.start && p->root.start) {
          if (p->count == PACKAGES) exhausted();
          p->packages[p->count++] = (Package){p->name, p->root, p->library};
        }
      } while (accept(p, ','));
      expect(p, ']');
      break;
    case '{':
      p->at++;
      if (accept(p, '}')) break;
      do {
        Slice key = string(p);
        expect(p, ':');
        if (depth == 2 && next(p) == '"') {
          Slice text = string(p);
          if (is(key, "name")) p->name = text;
          if (is(key, "rootUri")) p->root = text;
          if (is(key, "packageUri")) p->library = text;
        } else {
          value(p, depth + 1);
        }
      } while (accept(p, ','));
      expect(p, '}');
      break;
    default: {
      char *end;
      strtod(p->at, &end);
      if (end == p->at) outside();
      p->at = end;
    }
  }
}
static char *read_all(const char *path) {
  int file = open(path, O_RDONLY | O_CLOEXEC);
  struct stat status;
  if (file < 0 || fstat(file, &status)) outside();
  char *text = malloc(status.st_size + 1);
  if (!text) exhausted();
  int64_t length = 0;
  for (ssize_t count; length < status.st_size; length += count)
    if ((count = read(file, text + length, status.st_size - length)) <= 0)
      outside();
  if (close(file)) outside();
  text[length] = 0;
  return text;
}
/* Joins `part`, whose leading dots go up, to the directory that ends at `to`. */
static char *join(char *start, char *to, Slice part, bool directory) {
  while (part.length > 0) {
    const char *slash = memchr(part.start, '/', part.length);
    int64_t count = slash ? slash - part.start : part.length;
    if (count == 2 && memcmp(part.start, "..", 2) == 0) {
      if (to > start + 1) to--;
      while (to > start && to[-1] != '/') to--;
    } else if (count != 1 || *part.start != '.') {
      memcpy(to, part.start, count);
      to += count;
      if (slash) *to++ = '/';
    }
    count += slash != NULL;
    part = (Slice){part.start + count, part.length - count};
  }
  if (directory && to[-1] != '/') *to++ = '/';
  return to;
}
static const Package *find(const Parser *p, const char *name) {
  int64_t length = strlen(name);
  for (int64_t i = 0; i < p->count; i++) {
    Slice other = p->packages[i].name;
    if (other.length == length && memcmp(other.start, name, length) == 0)
      return &p->packages[i];
  }
  return NULL;
}
/* The configuration is in the directory `home`, which ends with a slash. */
HOT char *resolve(const Parser *p, const char *home, int64_t length,
                  const char *name, const char *path) {
  const Package *package = find(p, name);
  if (!package) return NULL;
  char *result = malloc(7 + length + package->root.length +
                        package->library.length + strlen(path) + 3);
  if (!result) exhausted();
  memcpy(result, "file://", 7);
  char *start = result + 7, *to = start + length;
  memcpy(start, home, length);
  to = join(start, to, package->root, true);
  to = join(start, to, package->library, true);
  *join(start, to, (Slice){path, strlen(path)}, false) = 0;
  return result;
}
int64_t run(const char *name, const char *path, const char *expected, int64_t n) {
  const char *config = getenv("DARTC_PACKAGE_CONFIG");
  char *text = config ? read_all(config) : NULL;
  Parser p = {.at = text};
  if (text) {
    value(&p, 0);
    if (next(&p)) outside();
  }
  int64_t length = config ? strrchr(config, '/') + 1 - config : 0, total = 0;
  for (int64_t i = 0; i < n; i++) {
    char *place = resolve(&p, config, length, name, path);
    total += place && expected ? strcmp(place, expected) == 0 : place == expected;
    free(place);
  }
  free(text);
  return total;
}
```

## AArch64

```asm arm64.S
#include "texts.h"
/* A package has its name, its root and its library, each with where it starts
   and its length. The packages and their count are parts of the parser. */
#define PACKAGES 56
#define COUNT 824
#define ROOT 16
#define LIBRARY 32
#define SIZE 48
/* Joins the x2 units at x1 to the directory that ends at x0 and began at
   x3. */
Ljoin:
  add x4, x1, x2
1:
  cmp x1, x4
  b.eq 4f
  ldrb w9, [x1], #1
  cmp w9, #'.'
  b.eq 5f
2:
  strb w9, [x0], #1
  cmp w9, #'/'
  b.eq 1b
  cmp x1, x4
  b.eq 4f
  ldrb w9, [x1], #1
  b 2b
4:
  ret
5:
  cmp x1, x4
  b.eq 4b
  ldrb w10, [x1]
  cmp w10, #'/'
  b.eq 8f
  cmp w10, #'.'
  b.ne 2b
  add x5, x1, #1
  cmp x5, x4
  b.eq 6f
  ldrb w10, [x5]
  cmp w10, #'/'
  b.ne 2b
6:
  mov x1, x5
  add x9, x3, #1
  cmp x0, x9
  b.ls 7f
  sub x0, x0, #1
7:
  cmp x0, x3
  b.eq 9f
  ldurb w9, [x0, #-1]
  cmp w9, #'/'
  b.eq 9f
  sub x0, x0, #1
  b 7b
8:
  add x1, x1, #1
  b 1b
9:
  cmp x1, x4
  b.ne 8b
  ret
.globl NAME(resolve)
NAME(resolve):
  stp x29, x30, [sp, #-64]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  stp x21, x22, [sp, #32]
  str x23, [sp, #48]
  mov x19, x0
  mov x20, x1
  mov x21, x2
  mov x22, x4
  mov x23, x3
  mov x0, x3
  bl NAME(strlen)
  ldr x9, [x19, #COUNT]
  add x19, x19, #PACKAGES
  add x9, x9, x9, lsl #1
  add x9, x19, x9, lsl #4
/* Goes over two packages at once to the first that has the length. There is
   room for an even number, so one after the last can be read. */
0:
  cmp x19, x9
  b.hs Lreturn
  ldr x10, [x19, #8]
  ldr x11, [x19, #SIZE + 8]
  add x19, x19, #2 * SIZE
  cmp x10, x0
  ccmp x11, x0, #4, ne
  b.ne 0b
  sub x19, x19, #2 * SIZE
1:
  cmp x19, x9
  b.eq Lreturn
  ldp x10, x11, [x19], #SIZE
  cmp x11, x0
  b.ne 1b
  mov x12, x23
  subs x11, x11, #8
  b.lo 3f
/* The last eight units of a length that is no multiple are read again. */
2:
  ldr x13, [x10], #8
  ldr x14, [x12], #8
  cmp x13, x14
  b.ne 1b
  cbz x11, 5f
  subs x11, x11, #8
  b.hs 2b
  add x10, x10, x11
  add x12, x12, x11
  mov x11, #0
  b 2b
3:
  adds x11, x11, #8
4:
  b.eq 5f
  ldrb w13, [x10], #1
  ldrb w14, [x12], #1
  cmp w13, w14
  b.ne 1b
  subs x11, x11, #1
  b 4b
5:
  sub x19, x19, #SIZE
  mov x0, x22
  bl NAME(strlen)
  mov x23, x0
  ldr x9, [x19, #ROOT + 8]
  ldr x10, [x19, #LIBRARY + 8]
  add x0, x0, x21
  add x0, x0, x9
  add x0, x0, x10
  add x0, x0, #10
  bl NAME(malloc)
  cbz x0, 7f
  adr x9, 8f
  ldr x10, [x9]
  str x10, [x0], #7
  mov x1, x20
  mov x2, x21
  mov x20, x0
  bl Lcopy
  mov x3, x20
  ldp x1, x2, [x19, #ROOT]
  bl Ljoin
  ldurb w9, [x0, #-1]
  mov w10, #'/'
  cmp w9, w10
  b.eq 5f
  strb w10, [x0], #1
5:
  ldp x1, x2, [x19, #LIBRARY]
  bl Ljoin
  ldurb w9, [x0, #-1]
  mov w10, #'/'
  cmp w9, w10
  b.eq 6f
  strb w10, [x0], #1
6:
  mov x1, x22
  mov x2, x23
  bl Ljoin
  strb wzr, [x0]
  sub x19, x20, #7
  b 1f
Lreturn:
  mov x19, #0
1:
  mov x0, x19
  ldr x23, [sp, #48]
  ldp x21, x22, [sp, #32]
  ldp x19, x20, [sp, #16]
  ldp x29, x30, [sp], #64
  ret
7:
  bl NAME(exhausted)
.p2align 3
8:
  .ascii "file:///"
```

## System V AMD64

```asm x64.S
#include "texts.h"
/* A package has its name, its root and its library, each with where it starts
   and its length. The packages and their count are parts of the parser. */
#define PACKAGES 56
#define COUNT 824
#define ROOT 16
#define LIBRARY 32
#define SIZE 48
/* Joins the rdx units at rsi to the directory that ends at rdi and began at
   r12. */
.Ljoin:
  lea (%rsi,%rdx), %rcx
1:
  cmp %rcx, %rsi
  je 4f
  movzbl (%rsi), %eax
  inc %rsi
  cmp $'.', %al
  je 5f
2:
  mov %al, (%rdi)
  inc %rdi
  cmp $'/', %al
  je 1b
  cmp %rcx, %rsi
  je 4f
  movzbl (%rsi), %eax
  inc %rsi
  jmp 2b
4:
  ret
5:
  cmp %rcx, %rsi
  je 4b
  cmpb $'/', (%rsi)
  je 8f
  cmpb $'.', (%rsi)
  jne 2b
  lea 1(%rsi), %r8
  cmp %rcx, %r8
  je 6f
  cmpb $'/', (%r8)
  jne 2b
6:
  mov %r8, %rsi
  lea 1(%r12), %rax
  cmp %rax, %rdi
  jbe 7f
  dec %rdi
7:
  cmp %r12, %rdi
  je 9f
  cmpb $'/', -1(%rdi)
  je 9f
  dec %rdi
  jmp 7b
8:
  inc %rsi
  jmp 1b
9:
  cmp %rcx, %rsi
  jne 8b
  ret
.globl resolve
.hidden resolve
resolve:
  push %rbp
  push %rbx
  push %r12
  push %r13
  push %r14
  mov %rdi, %rbx
  mov %rsi, %r12
  mov %rdx, %r13
  mov %r8, %rbp
  mov %rcx, %r14
  mov %rcx, %rdi
  call strlen@PLT
  mov COUNT(%rbx), %rdx
  add $PACKAGES, %rbx
  lea (%rdx,%rdx,2), %rdx
  shl $4, %rdx
  add %rbx, %rdx
/* Goes over two packages at once to the first that has the length. There is
   room for an even number, so one after the last can be read. */
0:
  cmp %rdx, %rbx
  jae .Lnone
  cmp %rax, 8(%rbx)
  je 1f
  add $2 * SIZE, %rbx
  cmp %rax, 8 - SIZE(%rbx)
  jne 0b
  sub $SIZE, %rbx
1:
  cmp %rdx, %rbx
  je .Lnone
  add $SIZE, %rbx
  cmp %rax, 8 - SIZE(%rbx)
  jne 1b
  mov -SIZE(%rbx), %rsi
  mov %r14, %rdi
  mov %rax, %rcx
  sub $8, %rcx
  jb 3f
/* The last eight units of a length that is no multiple are read again. */
2:
  mov (%rsi), %r8
  cmp (%rdi), %r8
  jne 1b
  test %rcx, %rcx
  je 5f
  mov $8, %r8d
  cmp %r8, %rcx
  cmovb %rcx, %r8
  add %r8, %rsi
  add %r8, %rdi
  sub %r8, %rcx
  jmp 2b
3:
  add $8, %rcx
4:
  je 5f
  movzbl (%rsi), %r8d
  cmp (%rdi), %r8b
  jne 1b
  inc %rsi
  inc %rdi
  dec %rcx
  jmp 4b
5:
  sub $SIZE, %rbx
  mov %rbp, %rdi
  call strlen@PLT
  mov %rax, %r14
  lea 10(%rax,%r13), %rdi
  add ROOT + 8(%rbx), %rdi
  add LIBRARY + 8(%rbx), %rdi
  call malloc@PLT
  test %rax, %rax
  je 8f
  movabs $0x2f2f2f3a656c6966, %rcx
  mov %rcx, (%rax)
  lea 7(%rax), %rdi
  mov %r12, %rsi
  mov %r13, %rdx
  mov %rdi, %r12
  call .Lcopy
  mov ROOT(%rbx), %rsi
  mov ROOT + 8(%rbx), %rdx
  call .Ljoin
  cmpb $'/', -1(%rdi)
  je 6f
  movb $'/', (%rdi)
  inc %rdi
6:
  mov LIBRARY(%rbx), %rsi
  mov LIBRARY + 8(%rbx), %rdx
  call .Ljoin
  cmpb $'/', -1(%rdi)
  je 7f
  movb $'/', (%rdi)
  inc %rdi
7:
  mov %rbp, %rsi
  mov %r14, %rdx
  call .Ljoin
  movb $0, (%rdi)
  lea -7(%r12), %rax
9:
  pop %r14
  pop %r13
  pop %r12
  pop %rbx
  pop %rbp
  ret
.Lnone:
  xor %eax, %eax
  jmp 9b
8:
  call exhausted
```
