# Files, links and missing paths

The programs [open](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/io/file.dart#L479-L488), read and close
one file of 4,096 bytes (`read`), find [where a link
leads](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/io/file_system_entity.dart#L341-L373) (`link`) and ask for
[the type](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/io/file_system_entity.dart#L711-L722) of a path
that is missing (`missing`). A program that only reads [the current
directory](resolution.md) is measured alone.

The file is written first and stays in the cache. Its bytes are 1, so a read
adds 4,096. A link adds one if it leads to the file, and so does a missing path.

The C makes the same system calls to open, read and close, and one more to
refuse a directory. Both ask
`realpath`, or its work with `readlink` where a program has no C library.

## Native measurements

At [47e13aed9](https://github.com/medz/dartc/commit/47e13aed9) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `read 100000` | 3893 M | 3899 M | 1.00 | 156 ms | 150 ms | 1.04 |
| `link 50000` | 3231 M | 3237 M | 1.00 | 87.6 ms | 87.7 ms | 1.00 |
| `missing 200000` | 712 M | 699 M | 1.02 | 61.4 ms | 56.9 ms | 1.08 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.2 / 1.5 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 43,356 / 1,304 | 42,864 / 1,548 | 45,664 / 1,423 |
| File | 82,503 / 34,952 | 69,792 / 71,888 | 71,152 / 17,272 |

The kernel takes most of the time. An open for reading asks whether the file is a
directory, which takes about 0.2 µs on Linux: the C without that needs 128 ms
there. A link takes three calls of the kernel, where `realpath` of the C library
takes six, and a missing path one in both. The bytes of a file go to new memory
each time, and the C reads to the block that it has just freed.

### Assembly

The processor time by who uses it, at
[47e13aed9](https://github.com/medz/dartc/commit/47e13aed9), the median of seven
runs:

| Input, user / system in ms | macOS: dartc | C | Linux ARM64: dartc | C |
| --- | ---: | ---: | ---: | ---: |
| `read 100000` | 37.8 / 1055 | 40.0 / 1050 | 34.2 / 122 | 28.0 / 125 |
| `link 50000` | 98.2 / 811 | 98.6 / 813 | 15.1 / 72.3 | 25.9 / 61.8 |
| `missing 200000` | 23.7 / 179 | 21.0 / 177 | 13.0 / 48.8 | 12.1 / 45.5 |

In the C the kernel has 96% of the time of `read`, 89% of `link` and 89% of
`missing`. The rest is `malloc`, `realpath` and the wrappers of the system calls
in the C library, which an assembly control would call too, so there is none.
For the same rest dartc needs 0.9, 1.0 and 1.1 times the user time on macOS.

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
  struct stat status;
  if (file < 0 || fstat(file, &status) || S_ISDIR(status.st_mode)) outside();
  uint8_t *bytes = malloc(4096);
  if (!bytes) exhausted();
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
