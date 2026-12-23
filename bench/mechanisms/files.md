# Files, links and missing paths

The programs [open](../../std/lib/io/file.dart#L479-L488), read and close
one file of 4,096 bytes (`read`), find [where a link
leads](../../std/lib/io/file_system_entity.dart#L341-L373) (`link`) and ask for
[the type](../../std/lib/io/file_system_entity.dart#L711-L722) of a path
that is missing (`missing`). A program that only reads [the current
directory](resolution.md) is measured alone.

The file is written first and stays in the cache. Its bytes are 1, so a read
adds 4,096. A link adds one if it leads to the file, and so does a missing path.

The C makes the same system calls, one each to open, read and close. Both ask
`realpath`, or its work with `readlink` where a program has no C library.

## Native measurements

At [31c99ba68](https://github.com/medz/dartc/commit/31c99ba68) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `read 100000` | 4117 M | 3919 M | 1.05 | 166 ms | 130 ms | 1.28 |
| `link 50000` | 3231 M | 3234 M | 1.00 | 89.8 ms | 87.7 ms | 1.02 |
| `missing 200000` | 856 M | 700 M | 1.22 | 77.1 ms | 56.0 ms | 1.38 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.2 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 43,964 / 1,220 | 43,712 / 1,460 | 46,256 / 1,327 |
| File | 98,921 / 34,880 | 70,816 / 71,728 | 71,608 / 17,096 |

The kernel takes most of the time. For each file dartc also asks whether it is a
directory, which it refuses to open: four calls of the kernel for three of the C. A
link takes three calls, where `realpath` of the C library takes six, and a missing
path one in both. The rest is the text of the path and the object for the failure of
`missing`.

### Assembly

The processor time by who uses it, at
[98a0e7034](https://github.com/medz/dartc/commit/98a0e7034), the median of seven
runs:

| Input, user / system in ms | macOS: dartc | C | Linux ARM64: dartc | C |
| --- | ---: | ---: | ---: | ---: |
| `read 100000` | 54.3 / 1133 | 38.0 / 1086 | 32.1 / 125 | 24.0 / 116 |
| `link 50000` | 98.9 / 821 | 99.6 / 831 | 22.2 / 67.6 | 26.8 / 61.6 |
| `missing 200000` | 65.1 / 188 | 20.5 / 181 | 35.7 / 47.4 | 12.0 / 44.8 |

In the C the kernel has 97% of the time of `read`, 89% of `link` and 90% of
`missing`. The rest is `malloc`, `realpath` and the wrappers of the system calls
in the C library, which an assembly control would call too, so there is none.
For the same rest dartc needs 1.4, 1.0 and 3.2 times the user time on macOS.

## Program and expected output

```dart program.dart
// Arguments: read 100000
// Arguments: link 50000
// Arguments: missing 200000

import 'dart:io';

int read(File file) {
  final open = file.openSync();
  final bytes = open.readSync(4096);
  open.closeSync();
  return bytes.length * bytes[bytes.length - 1];
}

void main(List<String> args) {
  final kind = args[0], n = int.parse(args[1]);
  final directory = Directory.systemTemp.createTempSync('files');
  final file = File('${directory.path}/file')
    ..writeAsBytesSync(List.filled(4096, 1));
  final link = Link('${directory.path}/link')..createSync(file.path);
  final target = file.resolveSymbolicLinksSync();
  var total = 0;
  for (var i = 0; i < n; i++) {
    switch (kind) {
      case 'read':
        total += read(file);
      case 'link':
        if (link.resolveSymbolicLinksSync() == target) total++;
      default:
        final type = FileSystemEntity.typeSync('${directory.path}/none');
        if (type == FileSystemEntityType.notFound) total++;
    }
  }
  directory.deleteSync(recursive: true);
  print(total);
}
```

```text stdout.read
409600000
```

```text stdout.link
50000
```

```text stdout.missing
200000
```

## Common native caller

```c caller.c
#include "caller.h"
#include <fcntl.h>
#include <limits.h>
#include <unistd.h>
extern int64_t run(const char *, const char *, int64_t, char);
int main(int argc, char **argv) {
  const char *parent = getenv("TMPDIR");
  char directory[PATH_MAX], file[PATH_MAX + 8], link[PATH_MAX + 8];
  snprintf(directory, sizeof directory, "%s/filesXXXXXX", parent ? parent : "/tmp");
  if (!mkdtemp(directory)) return 1;
  snprintf(file, sizeof file, "%s/file", directory);
  snprintf(link, sizeof link, "%s/link", directory);
  char bytes[4096];
  memset(bytes, 1, sizeof bytes);
  int to = open(file, O_WRONLY | O_CREAT, 0600);
  if (to < 0 || write(to, bytes, sizeof bytes) != sizeof bytes || close(to) ||
      symlink(file, link))
    return 1;
  long long total = run(directory, file, input(argv[2]), argv[1][0]);
  if (unlink(link) || unlink(file) || rmdir(directory)) return 1;
  printf("%lld\n", total);
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
static char *join(const char *directory, const char *name) {
  size_t first = strlen(directory), second = strlen(name);
  char *path = malloc(first + second + 2);
  if (!path) exhausted();
  memcpy(path, directory, first);
  path[first] = '/';
  memcpy(path + first + 1, name, second + 1);
  return path;
}
static __attribute__((noinline)) int64_t read_all(const char *path) {
  int file = open(path, O_RDONLY | O_CLOEXEC);
  uint8_t *bytes = malloc(4096);
  if (file < 0 || !bytes) exhausted();
  ssize_t count = read(file, bytes, 4096);
  if (count <= 0 || close(file)) outside();
  int64_t result = count * bytes[count - 1];
  free(bytes);
  return result;
}
int64_t run(const char *directory, const char *path, int64_t n, char kind) {
  char target[PATH_MAX];
  if (!realpath(path, target)) outside();
  char *link = join(directory, "link");
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++) {
    if (kind == 'r') {
      total += read_all(path);
    } else if (kind == 'l') {
      char *found = realpath(link, NULL);
      if (!found) outside();
      total += strcmp(found, target) == 0;
      free(found);
    } else {
      struct stat status;
      char *none = join(directory, "none");
      total += stat(none, &status) != 0 && errno == ENOENT;
      free(none);
    }
  }
  free(link);
  return total;
}
```
