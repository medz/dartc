# Changes in a directory

[A watched directory](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/io/file_system_entity.dart#L427-L468) gets
one new file after the other, each once the event for the last arrived
(`deliver`), or is only watched and left alone again (`subscribe`). Each event with
the name of the awaited file adds one, and so does each subscription.

The C asks the same service: `inotify` on Linux and FSEvents without a delay on
macOS, whose events come through a run loop. How long the system waits before it
tells of a change is part of the elapsed time, so compare the time of the
processor for the work.

## Native measurements

At [89b45e3a2](https://github.com/medz/dartc/commit/89b45e3a2) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `deliver 200` | 236 M | 209 M | 1.13 | 3.21 ms | 2.82 ms | 1.14 |
| `subscribe 500` | 134 M | 118 M | 1.14 | 26.5 ms | 23.0 ms | 1.15 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 9.3 / 5.2 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 96,264 / 1,336 | 79,536 / 1,296 | 82,224 / 1,210 |
| File | 181,081 / 35,456 | 163,232 / 71,536 | 163,584 / 16,896 |

Both ask first whether the path is a directory. Most of the time of `subscribe` on
macOS is in calls of the kernel for the queue and the port of the event stream.
On Linux both make the same calls, as dartc adds an `inotify` to the queue of its
event loop only if it still listens when it waits. The C delivers its events on the
run loop of its thread on macOS.

### Assembly

The processor time by who uses it, at
[89b45e3a2](https://github.com/medz/dartc/commit/89b45e3a2), the median of seven
runs:

| Input, user / system in ms | macOS: dartc | C | Linux ARM64: dartc | C |
| --- | ---: | ---: | ---: | ---: |
| `deliver 200` | 10.1 / 56.0 | 7.1 / 50.8 | 0.0 / 3.6 | 0.0 / 3.0 |
| `subscribe 500` | 12.9 / 30.1 | 10.5 / 28.2 | 0.0 / 25.8 | 0.0 / 18.5 |

The C only calls the service of the system, so there is no assembly control. The
user time is that of its library on macOS. On Linux the times are near the clock
tick of the kernel, and only their sums tell something.

## Program and expected output

```dart program.dart
// Arguments: deliver 200
// Arguments: subscribe 500

import 'dart:async';
import 'dart:io';

Future<int> deliver(Directory directory, int n) async {
  final events = StreamIterator(
    directory.watch(events: FileSystemEvent.create),
  );
  var next = events.moveNext();
  for (var i = 0; i < n; i++) {
    File('${directory.path}/file$i').createSync();
    while (await next && !events.current.path.endsWith('/file$i')) {
      next = events.moveNext();
    }
    next = events.moveNext();
  }
  await events.cancel();
  return n;
}

Future<void> main(List<String> args) async {
  final n = int.parse(args[1]);
  final directory = Directory.systemTemp.createTempSync('watching');
  var total = 0;
  if (args[0] == 'deliver') {
    total = await deliver(directory, n);
  } else {
    for (; total < n; total++) {
      await directory.watch().listen(null).cancel();
    }
  }
  directory.deleteSync(recursive: true);
  print(total);
}
```

```text stdout.deliver
200
```

```text stdout.subscribe
500
```

## Common native caller

```c caller.c
// Links on macos: -framework CoreServices
#include "caller.h"
#include <limits.h>
#include <unistd.h>
extern int64_t deliver(const char *, int64_t), subscribe(const char *, int64_t);
int main(int argc, char **argv) {
  const char *parent = getenv("TMPDIR");
  char made[PATH_MAX], directory[PATH_MAX];
  int64_t n = input(argv[2]), total;
  snprintf(made, sizeof made, "%s/watchingXXXXXX", parent ? parent : "/tmp");
  if (!mkdtemp(made) || !realpath(made, directory)) return 1;
  if (argv[1][0] == 'd') {
    total = deliver(directory, n);
    for (int64_t i = 0; i < n; i++) {
      char path[PATH_MAX + 32];
      snprintf(path, sizeof path, "%s/file%lld", directory, (long long)i);
      if (unlink(path)) return 1;
    }
  } else {
    total = subscribe(directory, n);
  }
  if (rmdir(directory)) return 1;
  printf("%lld\n", (long long)total);
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
static char awaited[32];
static bool arrived;
/* Each event tells whether it is about a directory. */
static bool is_directory(const char *path) {
  struct stat status;
  if (stat(path, &status)) outside();
  return S_ISDIR(status.st_mode);
}
static void on_created(const char *name) {
  if (strcmp(name, awaited) == 0) arrived = true;
}
#ifdef __APPLE__
#include <CoreServices/CoreServices.h>
typedef FSEventStreamRef Watch;
static void on_events(ConstFSEventStreamRef stream, void *context, size_t count,
                      void *paths, const FSEventStreamEventFlags *flags,
                      const FSEventStreamEventId *ids) {
  for (size_t i = 0; i < count; i++) {
    const char *name = strrchr(((char **)paths)[i], '/');
    if (flags[i] & kFSEventStreamEventFlagItemCreated && name)
      on_created(name + 1);
  }
}
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static Watch start(const char *directory) {
  /* The events have the path without links. */
  char resolved[PATH_MAX];
  if (!is_directory(directory) || !realpath(directory, resolved)) outside();
  CFStringRef path =
      CFStringCreateWithCString(NULL, resolved, kCFStringEncodingUTF8);
  CFArrayRef paths =
      CFArrayCreate(NULL, (const void **)&path, 1, &kCFTypeArrayCallBacks);
  FSEventStreamRef stream = FSEventStreamCreate(
      NULL, on_events, NULL, paths, kFSEventStreamEventIdSinceNow, 0,
      kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer);
  CFRelease(paths);
  CFRelease(path);
  if (!stream) outside();
  FSEventStreamScheduleWithRunLoop(stream, CFRunLoopGetCurrent(),
                                   kCFRunLoopDefaultMode);
  if (!FSEventStreamStart(stream)) outside();
  return stream;
}
static void stop(Watch stream) {
  FSEventStreamStop(stream);
  FSEventStreamInvalidate(stream);
  FSEventStreamRelease(stream);
}
static void wait_for(Watch stream) {
  CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1e10, true);
}
#else
#include <sys/inotify.h>
typedef int Watch;
static Watch start(const char *directory) {
  if (!is_directory(directory)) outside();
  int queue = inotify_init1(IN_CLOEXEC);
  if (queue < 0 || inotify_add_watch(queue, directory, IN_CREATE) < 0) outside();
  return queue;
}
static void stop(Watch queue) { close(queue); }
static void wait_for(Watch queue) {
  _Alignas(struct inotify_event) char events[4096];
  ssize_t count = read(queue, events, sizeof events);
  if (count <= 0) outside();
  for (char *at = events; at < events + count;) {
    const struct inotify_event *event = (const struct inotify_event *)at;
    if (event->len > 0) on_created(event->name);
    at += sizeof *event + event->len;
  }
}
#endif
int64_t deliver(const char *directory, int64_t n) {
  Watch watch = start(directory);
  for (int64_t i = 0; i < n; i++) {
    char path[PATH_MAX + 32];
    snprintf(awaited, sizeof awaited, "file%lld", (long long)i);
    snprintf(path, sizeof path, "%s/%s", directory, awaited);
    arrived = false;
    int file = open(path, O_WRONLY | O_CREAT | O_CLOEXEC, 0666);
    if (file < 0 || close(file)) outside();
    while (!arrived) wait_for(watch);
  }
  stop(watch);
  return n;
}
int64_t subscribe(const char *directory, int64_t n) {
  for (int64_t i = 0; i < n; i++) stop(start(directory));
  return n;
}
```
