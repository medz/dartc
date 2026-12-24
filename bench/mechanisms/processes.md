# Child processes

[`Process.run`](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/io/process.dart#L382-L439) starts `/bin/echo`
and collects its output (`output`), or a shell that writes to both streams and
exits with three (`both`). One child runs at a time.

`echo` writes `text` and a line feed: five characters. The shell writes four to
each stream, which gives 11 with its exit status. Most of the time belongs to the
system and the child, which both programs have in common.

The C waits for both pipes with `poll` and then for the child. It decodes nothing,
since ASCII is its own text, but checks that each byte is.

## Native measurements

At [47e13aed9](https://github.com/medz/dartc/commit/47e13aed9) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `output 300` | 213 M | 205 M | 1.04 | 92.5 ms | 94.8 ms | 0.98 |
| `both 200` | 169 M | 160 M | 1.06 | 58.5 ms | 61.4 ms | 0.95 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.1 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 107,500 / 1,388 | 106,992 / 1,560 | 109,904 / 1,660 |
| File | 197,451 / 34,768 | 211,104 / 71,816 | 211,968 / 16,992 |

Starting the child takes the time. On both systems the new process gets its
program without a copy of the memory of this one. On macOS the pipes and the end
of the child are events of queues, where the C calls `poll` and `waitpid`.

### Assembly

The processor time by who uses it, at
[47e13aed9](https://github.com/medz/dartc/commit/47e13aed9), the median of seven
runs:

| Input, user / system in ms | macOS: dartc | C | Linux ARM64: dartc | C |
| --- | ---: | ---: | ---: | ---: |
| `output 300` | 106 / 166 | 110 / 169 | 57.4 / 35.0 | 61.1 / 34.7 |
| `both 200` | 178 / 269 | 176 / 270 | 39.0 / 20.0 | 39.3 / 21.2 |

The times include those of the children. All samples of the C itself are in
system calls, and it looks at a few characters, so there is no assembly control.
What dartc adds for each child is less than the times vary.

## Program and expected output

```dart program.dart
// Arguments: output 300
// Arguments: both 200

import 'dart:io';

Future<void> main(List<String> args) async {
  final both = args[0] == 'both', n = int.parse(args[1]);
  var total = 0;
  for (var i = 0; i < n; i++) {
    final result = both
        ? await Process.run('/bin/sh', ['-c', 'echo one; echo two >&2; exit 3'])
        : await Process.run('/bin/echo', ['text']);
    total += result.exitCode;
    total += (result.stdout as String).length;
    total += (result.stderr as String).length;
  }
  print(total);
}
```

```text stdout.output
1500
```

```text stdout.both
2200
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t run(int64_t, char *const *);
int main(int argc, char **argv) {
  char *echo[] = {"/bin/echo", "text", NULL};
  char *shell[] = {"/bin/sh", "-c", "echo one; echo two >&2; exit 3", NULL};
  printf("%lld\n", (long long)run(input(argv[2]), argv[1][0] == 'b' ? shell : echo));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <spawn.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <unistd.h>
extern char **environ;
typedef struct Output { int64_t length, capacity; char *units; } Output;
static void check(int error) {
  if (error) outside();
}
static void pipe_pair(int *ends) {
  check(pipe(ends));
  for (int i = 0; i < 2; i++) check(fcntl(ends[i], F_SETFD, FD_CLOEXEC));
}
/* Whether there can be more. */
static bool collect(int file, Output *to) {
  if (to->length == to->capacity) {
    to->capacity = to->capacity ? 2 * to->capacity : 1024;
    to->units = realloc(to->units, to->capacity);
    if (!to->units) exhausted();
  }
  ssize_t count = read(file, to->units + to->length, to->capacity - to->length);
  if (count < 0) return errno == EINTR ? true : (outside(), false);
  for (ssize_t i = 0; i < count; i++)
    if (to->units[to->length + i] & 0x80) outside();
  to->length += count;
  return count > 0;
}
static int64_t once(char *const *command) {
  int out[2], err[2], in[2], status;
  pid_t child;
  posix_spawn_file_actions_t actions;
  pipe_pair(in);
  pipe_pair(out);
  pipe_pair(err);
  check(posix_spawn_file_actions_init(&actions));
  check(posix_spawn_file_actions_adddup2(&actions, in[0], 0));
  check(posix_spawn_file_actions_adddup2(&actions, out[1], 1));
  check(posix_spawn_file_actions_adddup2(&actions, err[1], 2));
  check(posix_spawn(&child, command[0], &actions, NULL, command, environ));
  check(posix_spawn_file_actions_destroy(&actions));
  check(close(in[0]) | close(out[1]) | close(err[1]) | close(in[1]));
  Output outputs[2] = {0};
  struct pollfd files[2] = {{out[0], POLLIN, 0}, {err[0], POLLIN, 0}};
  for (int open = 2; open > 0;) {
    if (poll(files, 2, -1) < 0 && errno != EINTR) outside();
    for (int i = 0; i < 2; i++) {
      if (files[i].fd < 0 || files[i].revents == 0) continue;
      if (collect(files[i].fd, &outputs[i])) continue;
      check(close(files[i].fd));
      files[i].fd = -1;
      open--;
    }
  }
  while (waitpid(child, &status, 0) < 0)
    if (errno != EINTR) outside();
  if (!WIFEXITED(status)) outside();
  free(outputs[0].units);
  free(outputs[1].units);
  return WEXITSTATUS(status) + outputs[0].length + outputs[1].length;
}
int64_t run(int64_t n, char *const *command) {
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++) total += once(command);
  return total;
}
```
