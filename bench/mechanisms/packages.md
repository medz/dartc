# Packages of a configuration

[`resolvePackageUriSync`](../../std/lib/isolate/isolate.dart#L380-L404) finds a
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

At [afe8340f9](https://github.com/medz/dartc/commit/afe8340f9) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `found 1000000` | 8.07 M | 7.20 M | 1.12 | 627 ms | 89.0 ms | 7.04 |
| `absent 3000000` | 7.63 M | 6.48 M | 1.18 | 126 ms | 15.4 ms | 8.15 |
| `none 5000000` | 819 M | 80.1 M | 10.23 | 204 ms | 18.6 ms | 10.98 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.4 / 1.5 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 151,688 / 3,700 | 146,160 / 8,980 | 148,864 / 8,974 |
| File | 263,113 / 35,248 | 267,424 / 72,600 | 265,584 / 26,000 |

`found` and `absent` run in a child, so their cycles on macOS leave it out. The
processor time has it, 6.2 and 5.5 times that of the C. dartc
resolves each URI by the general rules, and the C joins four known parts. In
`none` the C only finds an empty table, and dartc makes the text of null.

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
static __attribute__((noinline)) char *resolve(
    const Parser *p, const char *config, const char *name, const char *path) {
  const Package *package = find(p, name);
  if (!package) return NULL;
  int64_t length = strrchr(config, '/') + 1 - config;
  char *result = malloc(7 + length + package->root.length +
                        package->library.length + strlen(path) + 3);
  if (!result) exhausted();
  memcpy(result, "file://", 7);
  char *start = result + 7, *to = start + length;
  memcpy(start, config, length);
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
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++) {
    char *place = resolve(&p, config, name, path);
    total += place && expected ? strcmp(place, expected) == 0 : place == expected;
    free(place);
  }
  free(text);
  return total;
}
```
