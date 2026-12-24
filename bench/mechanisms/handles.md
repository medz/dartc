# Messages and handles of C

A program posts messages through [the function that C
gets](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/ffi/ffi.dart#L2585-L2591), each an integer (`integers`) or a
kibibyte (`bytes`), a thousand before it receives them. It finds the functions
for persistent handles in [their
table](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/ffi/ffi.dart#L2617-L2619) and keeps each new object by a
handle alone, for as long as a thousand others are made (`retain`). All calls go
through pointers, as those of a library do.

The numbers from 0 to n - 1 add up to n(n - 1)/2. A message of bytes adds its
length and its last byte, which is the number of the message modulo 256. So
200,000 add 204,800,000 and 25,493,856.

The C keeps a handle in a table that grows, with a list of the free places. A
message is a copy in memory of its own, in a queue with a lock and a condition.
It calls its functions directly and has no isolate, no scopes and no errors.

## Native measurements

At [f1fec224b](https://github.com/medz/dartc/commit/f1fec224b) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs of ten times as much work, divided by ten, and its C is that of GCC 12 with `-O3`.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `retain 1000000` | 118 M | 63.0 M | 1.87 | 28 ms | 9 ms | 3.1 |
| `integers 1000000` | 183 M | 92.0 M | 1.99 | 52 ms | 19 ms | 2.7 |
| `bytes 200000` | 81.4 M | 37.5 M | 2.17 | 23 ms | 47 ms | 0.5 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 3.1 / 2.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 115,976 / 1,548 | 114,368 / 1,892 | 119,797 / 1,824 |
| File | 214,115 / 51,352 | 216,000 / 71,856 | 231,224 / 17,064 |

Cycles leave out the time that a thread sleeps. Ten million integers take 0.49 s
on macOS and 0.24 s in the C, and two million messages of bytes 0.20 s and
0.09 s, each the median of 5 runs.

Each function of the table finds out which isolate the thread is in, and each
call of C saves the registers that an error of C has to restore, so `retain`
does both three times for an object. macOS has to be asked for the isolate,
while an executable of Linux has a thread-local word for it. The ratio is still
higher there, because the allocator of glibc makes the C twice as fast as on
macOS and dartc takes about the same time on both. The program holds the code for
every function of the table, since C finds them by name. A message goes through
the stream of its port and a future. Its bytes are copied twice, to the mailbox
and to the heap. The C copies them once, but on Linux two thirds of its time are
that of the system, while a mailbox uses its memory again.

### Linux x64

With the compiler of the commit that added this section, on an Intel Xeon at
2.1 GHz, a virtual machine that shares its processor, with the C of clang 18.1.3
and `-O2` and glibc 2.39. The time is that of the processor, the median of 11
runs of ten times as much work, divided by ten. A program against itself differs
by up to 15% there, so the instructions are the measure: those that Valgrind
3.22 counts with `--tool=callgrind` for a fifth of the work of `retain` and
`integers` and half of that of `bytes`, divided by the objects or messages.

| Input | dartc | C | dartc / C | Instructions for one: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `retain 1000000` | 42 ms | 14 ms | 3.0 | 563 | 189 | 3.0 |
| `integers 1000000` | 76 ms | 24 ms | 3.2 | 895 | 406 | 2.2 |
| `bytes 200000` | 38 ms | 31 ms | 1.2 | 1,498 | 752 | 2.0 |

The file has 228,792 bytes and its code 178,039, the C 17,168 and 4,370.

The isolate of the thread is two loads there, and the registers are saved in 15
instructions, so the two take 60 of the 563 of `retain`. The rest is spread over
calls that are each short. For an object there are three into C and out of it (45 and 122 with the locals that end), the three functions of the
table (77) with what they call for a place in a table and for a local (150),
and the loop, which compares two pointers in a call of 31. None of them has a
loop. The functions that they call are a few instructions, with a branch, and
stay calls. In `integers` the stream, its subscription, the zone and the future
of `moveNext` take about 350 of the 895, the mailbox with the object of C about
370 and the loop 140.

### Assembly

On macOS the allocator takes more than 90% of the time of `retain` in the C. In
`integers` it is the allocator and the lock, and in `bytes` they and `memcpy`. A
handle becomes its object in three loads, and what `delete` does after `free` is
what an author would write, so there is no assembly control:

```text
adrp x8, unused
ldr  x9, [x8, #:lo12:unused]
str  x9, [x20, x19, lsl #3]  ; the place leads to the next free one
str  x19, [x8, #:lo12:unused]
```

## Program and expected output

```dart program.dart
// Arguments: retain 1000000
// Arguments: integers 1000000
// Arguments: bytes 200000

import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

final class Named extends Struct {
  external Pointer<Uint8> name;
  external Pointer<Void> code;
}

final class Api extends Struct {
  @Int32()
  external int major;
  @Int32()
  external int minor;
  external Pointer<Named> functions;
}

/// A `Dart_CObject` with an integer or with bytes.
final class Message extends Struct {
  @Int32()
  external int type;
  external Value value;
}

final class Value extends Union {
  @Int64()
  external int integer;
  external Bytes bytes;
}

final class Bytes extends Struct {
  @Int32()
  external int type;
  @IntPtr()
  external int length;
  external Pointer<Uint8> values;
}

@Native<Pointer<Void> Function(Size, Size)>()
external Pointer<Void> calloc(int count, int size);

/// The code of the function of `dart_api_dl.h` with [name].
Pointer<Void> function(String name) {
  final api = NativeApi.initializeApiDLData.cast<Api>().ref;
  for (var at = api.functions; at.ref.name != nullptr; at += 1) {
    final text = at.ref.name;
    var i = 0;
    while (i < name.length && text[i] == name.codeUnitAt(i)) {
      i++;
    }
    if (i == name.length && text[i] == 0) return at.ref.code;
  }
  throw StateError(name);
}

final class Item(final int number);

/// An object that only its handle keeps, for as long as 1,000 others are made.
int retain(int n) {
  final create = function('Dart_NewPersistentHandle')
      .cast<NativeFunction<Pointer<Void> Function(Handle)>>()
      .asFunction<Pointer<Void> Function(Object)>();
  final read = function('Dart_HandleFromPersistent')
      .cast<NativeFunction<Handle Function(Pointer<Void>)>>()
      .asFunction<Object Function(Pointer<Void>)>();
  final delete = function('Dart_DeletePersistentHandle')
      .cast<NativeFunction<Void Function(Pointer<Void>)>>()
      .asFunction<void Function(Pointer<Void>)>();
  final handles = List.filled(1000, nullptr.cast<Void>());
  var total = 0;
  for (var i = 0; i < n; i++) {
    final old = handles[i % 1000];
    if (old != nullptr) {
      total += (read(old) as Item).number;
      delete(old);
    }
    handles[i % 1000] = create(Item(i));
  }
  for (final handle in handles) {
    total += (read(handle) as Item).number;
    delete(handle);
  }
  return total;
}

/// Posts [n] messages, 1,000 at a time, and adds up what arrives.
Future<int> post(int n, bool integers) async {
  final send = NativeApi.postCObject
      .cast<NativeFunction<Int8 Function(Int64, Pointer<Message>)>>()
      .asFunction<int Function(int, Pointer<Message>)>();
  final port = ReceivePort(), arrived = StreamIterator(port);
  final to = port.sendPort.nativePort;
  final message = calloc(1, sizeOf<Message>()).cast<Message>();
  const length = 1024;
  if (integers) {
    message.ref.type = 3;
  } else {
    message.ref.type = 7;
    message.ref.value.bytes
      ..type = 2
      ..length = length
      ..values = calloc(length, 1).cast();
  }
  var total = 0;
  for (var i = 0; i < n; i += 1000) {
    for (var j = i; j < i + 1000; j++) {
      if (integers) {
        message.ref.value.integer = j;
      } else {
        message.ref.value.bytes.values[length - 1] = j;
      }
      if (send(to, message) == 0) throw StateError('closed');
    }
    for (var j = i; j < i + 1000; j++) {
      await arrived.moveNext();
      total += switch (arrived.current) {
        final int number => number,
        final Uint8List bytes => bytes.length + bytes[length - 1],
        _ => 0,
      };
    }
  }
  await arrived.cancel();
  return total;
}

Future<void> main(List<String> args) async {
  final n = int.parse(args[1]);
  print(args[0] == 'retain' ? retain(n) : await post(n, args[0] == 'integers'));
}
```

```text stdout.retain
499999500000
```

```text stdout.integers
499999500000
```

```text stdout.bytes
230293856
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t retain(int64_t), post(int64_t, bool);
int main(int argc, char **argv) {
  int64_t n = input(argv[2]);
  printf("%lld\n", (long long)(argv[1][0] == 'r' ? retain(n)
                                                 : post(n, argv[1][0] == 'i')));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
static void *allocate(size_t bytes) {
  void *memory = malloc(bytes);
  if (!memory) exhausted();
  return memory;
}
typedef struct Item { int64_t number; } Item;
/* A handle is a place in a table that grows. A free one leads to the next. */
typedef union Place { Item *item; int64_t next; } Place;
static Place *places;
static int64_t capacity, unused = -1;
static __attribute__((noinline)) int64_t create(Item *item) {
  if (unused < 0) {
    int64_t length = capacity ? 2 * capacity : 16;
    places = realloc(places, length * sizeof(Place));
    if (!places) exhausted();
    for (int64_t i = capacity; i < length; i++)
      places[i].next = i + 1 < length ? i + 1 : -1;
    unused = capacity;
    capacity = length;
  }
  int64_t handle = unused;
  unused = places[handle].next;
  places[handle].item = item;
  return handle;
}
static __attribute__((noinline)) Item *held(int64_t handle) {
  return places[handle].item;
}
static __attribute__((noinline)) void delete(int64_t handle) {
  free(places[handle].item);
  places[handle].next = unused;
  unused = handle;
}
int64_t retain(int64_t n) {
  int64_t handles[1000], total = 0;
  for (int i = 0; i < 1000; i++) handles[i] = -1;
  for (int64_t i = 0; i < n; i++) {
    int64_t *at = &handles[i % 1000];
    if (*at >= 0) {
      total += held(*at)->number;
      delete(*at);
    }
    Item *item = allocate(sizeof(Item));
    item->number = i;
    *at = create(item);
  }
  for (int i = 0; i < 1000; i++) {
    if (handles[i] < 0) continue;
    total += held(handles[i])->number;
    delete(handles[i]);
  }
  return total;
}
/* What a sender keeps, and the copy of it that waits for the receiver. */
typedef struct Message {
  int type;
  int64_t length;
  union { int64_t integer; const uint8_t *bytes; };
} Message;
typedef struct Letter {
  struct Letter *next;
  Message message;
  uint8_t bytes[];
} Letter;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
static Letter *first, **last = &first;
static __attribute__((noinline)) bool send(const Message *message) {
  size_t length = message->type ? message->length : 0;
  Letter *letter = allocate(sizeof(Letter) + length);
  letter->next = NULL;
  letter->message = *message;
  if (length) {
    memcpy(letter->bytes, message->bytes, length);
    letter->message.bytes = letter->bytes;
  }
  pthread_mutex_lock(&lock);
  *last = letter;
  last = &letter->next;
  pthread_cond_signal(&changed);
  pthread_mutex_unlock(&lock);
  return true;
}
static __attribute__((noinline)) Letter *receive(void) {
  pthread_mutex_lock(&lock);
  while (!first) pthread_cond_wait(&changed, &lock);
  Letter *letter = first;
  first = letter->next;
  if (!first) last = &first;
  pthread_mutex_unlock(&lock);
  return letter;
}
int64_t post(int64_t n, bool integers) {
  enum { LENGTH = 1024 };
  uint8_t *bytes = calloc(LENGTH, 1);
  if (!bytes) exhausted();
  Message message = {.type = !integers, .length = LENGTH, .bytes = bytes};
  int64_t total = 0;
  for (int64_t i = 0; i < n; i += 1000) {
    for (int64_t j = i; j < i + 1000; j++) {
      if (integers) message.integer = j;
      else bytes[LENGTH - 1] = j;
      if (!send(&message)) exhausted();
    }
    for (int64_t j = i; j < i + 1000; j++) {
      Letter *letter = receive();
      total += letter->message.type
                   ? letter->message.length + letter->message.bytes[LENGTH - 1]
                   : letter->message.integer;
      free(letter);
    }
  }
  free(bytes);
  return total;
}
```
