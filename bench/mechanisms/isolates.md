# Messages between isolates

A second isolate answers [each
message](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/isolate/isolate.dart#L847-L905). It gets a copy of a list
of 1,000 objects, changes and adds up the copy (`copy`), or a mebibyte that [moves
without one](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/isolate/isolate.dart#L1052-L1062) and back
(`transfer`), for which each side makes a message of its bytes. [An isolate for one
computation](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/isolate/isolate.dart#L152-L253) starts and ends in
each round of the last program (`run`).

The numbers 0 to 999 are one more in the copy and add up to 500,500. The
original keeps its 499,500, which counts once. A mebibyte adds 1,048,576,
and each computation gives one more than its round, which adds up to n(n + 1)/2.

The C has a thread for an isolate and a mailbox with a lock and a condition for
each direction. It copies each object with `malloc`, and the receiver gives them
back. A message takes a copy of the mebibyte, as [its
constructor](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/isolate/isolate.dart#L1063-L1068) says, and moves as a
pointer. dartc also keeps shared objects shared, for
which the C puts the copy of an object in a table by its address.

## Native measurements

At [299dbe55b](https://github.com/medz/dartc/commit/299dbe55b) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `copy 5000` | 455 M | 407 M | 1.12 | 190 ms | 185 ms | 1.03 |
| `transfer 5000` | 828 M | 649 M | 1.28 | 390 ms | 365 ms | 1.07 |
| `run 2000` | 98 M | 104 M | 0.94 | 83 ms | 80 ms | 1.04 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 17.2 / 5.8 MB.
It does not grow with the isolates that ended: that of dartc is 2.7 MB for
`run 2000` and for `run 48000`.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 96,720 / 1,684 | 95,728 / 2,112 | 101,088 / 2,277 |
| File | 197,625 / 50,976 | 205,648 / 71,496 | 208,192 / 16,880 |

The receiver copies all objects of a message at once and then adds their address
to each reference. In `transfer` the bytes of earlier rounds stay until a
collection, so more of them are in use than in the C and the caches hold fewer: five
blocks on average with the one just made, and two in the C. On Linux the
allocator of dartc keeps as many freed blocks as are in use and one more, so the
two that a collection frees serve the next rounds: the system has 53 ms, and 49
in the C. While it kept one block of each size, `transfer` took 505 ms and `run`
87, since each round mapped one anew. An isolate has the memory and the stack of
the one before it. The system still makes a thread for each, and what it waits
with.

### Assembly

Of the samples of the C on macOS 61% wait for the other thread in `copy` and 59%
in `transfer`, which spends 37% in `memmove`. `run` makes a thread in each
round. The own loops of `copy` have 4%, and the rest is the allocator, so an
assembly control would measure the same calls and there is none.

## Program and expected output

```dart program.dart
// Arguments: copy 5000
// Arguments: transfer 5000
// Arguments: run 2000

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

final class Item(var int number);

int sum(List<Item> items) {
  var total = 0;
  for (final item in items) {
    total += item.number;
  }
  return total;
}

void answer(SendPort to) {
  final port = ReceivePort();
  to.send(port.sendPort);
  port.listen((message) {
    if (message is List<Item>) {
      for (final item in message) {
        item.number++;
      }
      to.send(sum(message));
    } else if (message is TransferableTypedData) {
      to.send(TransferableTypedData.fromList([message.materialize().asUint8List()]));
    } else {
      port.close();
    }
  });
}

Future<int> exchange(String kind, int n) async {
  final port = ReceivePort(), answers = StreamIterator(port);
  await Isolate.spawn(answer, port.sendPort);
  await answers.moveNext();
  final to = answers.current as SendPort;
  final items = [for (var i = 0; i < 1000; i++) Item(i)];
  var bytes = Uint8List(1 << 20);
  var total = kind == 'copy' ? sum(items) : 0;
  for (var i = 0; i < n; i++) {
    to.send(kind == 'copy' ? items : TransferableTypedData.fromList([bytes]));
    await answers.moveNext();
    switch (answers.current) {
      case final int sum:
        total += sum;
      case final TransferableTypedData data:
        bytes = data.materialize().asUint8List();
        total += bytes.length;
    }
  }
  to.send(null);
  await answers.cancel();
  return total;
}

Future<void> main(List<String> args) async {
  final n = int.parse(args[1]);
  if (args[0] != 'run') {
    print(await exchange(args[0], n));
    return;
  }
  var total = 0;
  for (var i = 0; i < n; i++) {
    total += await Isolate.run(() => i + 1);
  }
  print(total);
}
```

```text stdout.copy
2502999500
```

```text stdout.transfer
5242880000
```

```text stdout.run
2001000
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t exchange(int64_t, bool), run(int64_t);
int main(int argc, char **argv) {
  int64_t n = input(argv[2]);
  printf("%lld\n", (long long)(argv[1][0] == 'r' ? run(n)
                                                 : exchange(n, argv[1][0] == 'c')));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
typedef struct Item { int64_t number; } Item;
typedef struct List { int64_t length; Item *items[]; } List;
typedef struct Message {
  enum { ITEMS, BYTES, SUM, END } type;
  union { List *list; uint8_t *bytes; int64_t sum; };
  int64_t length;
} Message;
/* Holds one message, since each is answered before the next. */
typedef struct Mailbox {
  pthread_mutex_t lock;
  pthread_cond_t changed;
  bool full;
  Message message;
} Mailbox;
#define MAILBOX {PTHREAD_MUTEX_INITIALIZER, PTHREAD_COND_INITIALIZER, false, {0}}
static Mailbox questions = MAILBOX, answers = MAILBOX;
static void *allocate(size_t bytes) {
  void *memory = malloc(bytes);
  if (!memory) exhausted();
  return memory;
}
static void send(Mailbox *to, Message message) {
  pthread_mutex_lock(&to->lock);
  to->message = message;
  to->full = true;
  pthread_cond_signal(&to->changed);
  pthread_mutex_unlock(&to->lock);
}
static Message receive(Mailbox *from) {
  pthread_mutex_lock(&from->lock);
  while (!from->full) pthread_cond_wait(&from->changed, &from->lock);
  from->full = false;
  Message message = from->message;
  pthread_mutex_unlock(&from->lock);
  return message;
}
typedef struct Copy { const Item *from; Item *to; } Copy;
static List *copied(const List *list) {
  int64_t capacity = 16;
  while (capacity < 2 * list->length) capacity *= 2;
  Copy *copies = calloc(capacity, sizeof(Copy));
  if (!copies) exhausted();
  List *result = allocate(sizeof(List) + list->length * sizeof(Item *));
  result->length = list->length;
  for (int64_t i = 0; i < list->length; i++) {
    const Item *item = list->items[i];
    uint64_t at = (uintptr_t)item * 0x9e3779b97f4a7c15 >> 32;
    while (copies[at & (capacity - 1)].from &&
           copies[at & (capacity - 1)].from != item)
      at++;
    Copy *copy = &copies[at & (capacity - 1)];
    if (!copy->from) {
      *copy = (Copy){item, allocate(sizeof(Item))};
      *copy->to = *item;
    }
    result->items[i] = copy->to;
  }
  free(copies);
  return result;
}
static void release(List *list) {
  for (int64_t i = 0; i < list->length; i++) free(list->items[i]);
  free(list);
}
static int64_t sum(const List *list) {
  int64_t total = 0;
  for (int64_t i = 0; i < list->length; i++) total += list->items[i]->number;
  return total;
}
/* A message of its own with the bytes, which are no longer needed. */
static uint8_t *moved(uint8_t *bytes, int64_t length) {
  uint8_t *copy = memcpy(allocate(length), bytes, length);
  free(bytes);
  return copy;
}
static void *answer(void *unused) {
  for (;;) {
    Message message = receive(&questions);
    if (message.type == END) return NULL;
    if (message.type == ITEMS) {
      List *list = message.list;
      for (int64_t i = 0; i < list->length; i++) list->items[i]->number++;
      message = (Message){SUM, .sum = sum(list)};
      release(list);
    } else {
      message.bytes = moved(message.bytes, message.length);
    }
    send(&answers, message);
  }
}
int64_t exchange(int64_t n, bool copies) {
  pthread_t other;
  List *list = allocate(sizeof(List) + 1000 * sizeof(Item *));
  list->length = 1000;
  for (int64_t i = 0; i < 1000; i++) {
    list->items[i] = allocate(sizeof(Item));
    list->items[i]->number = i;
  }
  int64_t length = 1 << 20, total = copies ? sum(list) : 0;
  uint8_t *bytes = calloc(length, 1);
  if (!bytes || pthread_create(&other, NULL, answer, NULL)) exhausted();
  for (int64_t i = 0; i < n; i++) {
    send(&questions, copies ? (Message){ITEMS, .list = copied(list)}
                            : (Message){BYTES, .bytes = moved(bytes, length),
                                        .length = length});
    Message message = receive(&answers);
    if (message.type == BYTES) bytes = message.bytes;
    total += message.type == SUM ? message.sum : message.length;
  }
  send(&questions, (Message){.type = END});
  pthread_join(other, NULL);
  free(bytes);
  release(list);
  return total;
}
static void *compute(void *value) {
  int64_t *number = value;
  ++*number;
  return number;
}
int64_t run(int64_t n) {
  int64_t total = 0;
  for (int64_t i = 0; i < n; i++) {
    pthread_t thread;
    int64_t *number = allocate(sizeof(int64_t));
    *number = i;
    if (pthread_create(&thread, NULL, compute, number)) exhausted();
    pthread_join(thread, NULL);
    total += *number;
    free(number);
  }
  return total;
}
```
