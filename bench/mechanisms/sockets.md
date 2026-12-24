# Sockets of one process

A server and its clients are in one program and use the loopback address, so no
name is looked up. [A client](../../std/lib/io/socket.dart#L847-L857)
connects and both ends close in order (`connect`). One pair sends 16 bytes to and
fro (`message`), or 64 KiB at a time in one direction until the server has all of
them (`stream`).

A closed connection keeps its port for a while, 30 seconds on macOS, which has
16,384 of them. So `connect` makes few, and both programs fail alike when
repeated runs use up the ports. Wait between them.

Each connection adds one, each way of a message its 16 bytes, and the stream
its length.

The C waits with the queue of the system, `kqueue` or `epoll`, as dartc does, and
makes the same calls without blocking. It waits before it reads a message, as a
server that does not know its clients has to. Its buffer is one of 64 KiB for all
reads.

## Native measurements

At [89b45e3a2](https://github.com/medz/dartc/commit/89b45e3a2) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 5 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `connect 500` | 76.9 M | 76.5 M | 1.01 | 10.0 ms | 7.29 ms | 1.38 |
| `message 50000` | 2094 M | 2161 M | 0.97 | 187 ms | 157 ms | 1.19 |
| `stream 4000` | 123 M | 118 M | 1.04 | 34.7 ms | 24.9 ms | 1.40 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.4 / 1.5 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 186,824 / 4,708 | 179,360 / 6,716 | 184,736 / 7,666 |
| File | 361,641 / 100,976 | 384,160 / 137,592 | 384,896 / 86,960 |

macOS needs free ports, so its rows are the medians of five runs. Both make the same
three calls for each way of a message: wait, read and write. For a connection
dartc makes eight changes to what it waits for and the C two, as each program
part listens only while it awaits something. macOS takes them with the wait, and
Linux needs a call for each. In `stream` the C fills the socket
before it waits, and reads into the same memory each time. Each part that dartc
gives is a list of its own.

### Assembly

The processor time by who uses it, at
[89b45e3a2](https://github.com/medz/dartc/commit/89b45e3a2), the median of seven
runs:

| Input, user / system in ms | macOS: dartc | C | Linux ARM64: dartc | C |
| --- | ---: | ---: | ---: | ---: |
| `connect 500` | 5.0 / 18.3 | 2.2 / 19.6 | 2.9 / 7.7 | 0.0 / 7.2 |
| `message 50000` | 92.4 / 513 | 40.2 / 546 | 39.8 / 147 | 19.1 / 139 |
| `stream 4000` | 5.5 / 29.7 | 1.5 / 33.1 | 3.0 / 30.3 | 1.0 / 24.0 |

The kernel has 90% or more of the time of the C, and what is left are the
wrappers of its calls. An assembly control would make the same calls, so there
is none. dartc adds 0.4 µs of user time to a message and its answer, for the streams
and the event loop.

## Program and expected output

```dart program.dart
// Arguments: connect 500
// Arguments: message 50000
// Arguments: stream 4000

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

Future<int> connect(ServerSocket server, int n) async {
  final peers = StreamIterator(server);
  var total = 0;
  for (var i = 0; i < n; i++) {
    final client = await Socket.connect(server.address, server.port);
    await peers.moveNext();
    final peer = peers.current;
    await client.close();
    await peer.drain<void>();
    await peer.close();
    await client.drain<void>();
    total++;
  }
  await peers.cancel();
  return total;
}

Future<int> message(ServerSocket server, int n) async {
  final client = await Socket.connect(server.address, server.port);
  final peer = await server.first;
  client.setOption(SocketOption.tcpNoDelay, true);
  peer.setOption(SocketOption.tcpNoDelay, true);
  peer.listen(peer.add, onDone: peer.close);
  final bytes = Uint8List(16);
  var left = n, missing = 16, total = 0;
  client.add(bytes);
  await for (final part in client) {
    total += part.length;
    missing -= part.length;
    if (missing > 0) continue;
    missing = 16;
    if (--left == 0) {
      await client.close();
    } else {
      client.add(bytes);
    }
  }
  return 2 * total;
}

Future<int> stream(ServerSocket server, int n) async {
  final client = await Socket.connect(server.address, server.port);
  final peer = await server.first;
  Future<void> send() async {
    final bytes = Uint8List(1 << 16);
    for (var i = 0; i < n; i++) {
      client.add(bytes);
      await client.flush();
    }
    await client.close();
  }

  final sent = send();
  var total = 0;
  await for (final part in peer) {
    total += part.length;
  }
  await sent;
  await peer.close();
  await client.drain<void>();
  return total;
}

Future<void> main(List<String> args) async {
  final n = int.parse(args[1]);
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final total = await switch (args[0]) {
    'connect' => connect(server, n),
    'message' => message(server, n),
    _ => stream(server, n),
  };
  await server.close();
  print(total);
}
```

```text stdout.connect
500
```

```text stdout.message
1600000
```

```text stdout.stream
262144000
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t run(int64_t, char);
int main(int argc, char **argv) {
  printf("%lld\n", (long long)run(input(argv[2]), argv[1][0]));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/tcp.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>
static void check(bool holds) {
  if (!holds) outside();
}
/* The files with something to read after a wait, which gives their number. */
static int ready[8];
/* Tells once for each change that `file` can be read or written. */
#ifdef __APPLE__
#include <sys/event.h>
static int new_queue(void) { return kqueue(); }
static void watch(int queue, int file) {
  struct kevent changes[2];
  EV_SET(&changes[0], file, EVFILT_READ, EV_ADD | EV_CLEAR, 0, 0, NULL);
  EV_SET(&changes[1], file, EVFILT_WRITE, EV_ADD | EV_CLEAR, 0, 0, NULL);
  check(kevent(queue, changes, 2, NULL, 0, NULL) == 0);
}
static int wait_for(int queue) {
  struct kevent events[8];
  int readable = 0, count = kevent(queue, NULL, 0, events, 8, NULL);
  check(count > 0 || errno == EINTR);
  for (int i = 0; i < count; i++)
    if (events[i].filter == EVFILT_READ) ready[readable++] = events[i].ident;
  return readable;
}
#else
#include <sys/epoll.h>
static int new_queue(void) { return epoll_create1(EPOLL_CLOEXEC); }
static void watch(int queue, int file) {
  struct epoll_event event = {EPOLLIN | EPOLLOUT | EPOLLRDHUP | EPOLLET,
                              {.fd = file}};
  check(epoll_ctl(queue, EPOLL_CTL_ADD, file, &event) == 0);
}
static int wait_for(int queue) {
  struct epoll_event events[8];
  int readable = 0, count = epoll_wait(queue, events, 8, -1);
  check(count > 0 || errno == EINTR);
  for (int i = 0; i < count; i++)
    if (events[i].events & EPOLLIN) ready[readable++] = events[i].data.fd;
  return readable;
}
#endif
static int queue, server;
static struct sockaddr_in address;
static char buffer[1 << 16];
static int prepared(int file) {
  check(file >= 0 && fcntl(file, F_SETFL, O_NONBLOCK) == 0 &&
        fcntl(file, F_SETFD, FD_CLOEXEC) == 0);
  watch(queue, file);
  return file;
}
static bool blocks(void) {
  check(errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR);
  return true;
}
static void pair(int *client, int *peer) {
  int error = 0;
  socklen_t size = sizeof error;
  *client = prepared(socket(AF_INET, SOCK_STREAM, 0));
  if (connect(*client, (struct sockaddr *)&address, sizeof address) != 0) {
    struct sockaddr_in other;
    socklen_t length = sizeof other;
    check(errno == EINPROGRESS);
    while (getpeername(*client, (struct sockaddr *)&other, &length) != 0)
      wait_for(queue);
  }
  check(getsockopt(*client, SOL_SOCKET, SO_ERROR, &error, &size) == 0 && !error);
  int file;
  while ((file = accept(server, NULL, NULL)) < 0 && blocks()) wait_for(queue);
  *peer = prepared(file);
}
/* Reads what is there: its length, zero at the end or less for nothing. */
static ssize_t receive(int file) {
  ssize_t count = read(file, buffer, sizeof buffer);
  if (count < 0) blocks();
  return count;
}
static void read_end(int file) {
  ssize_t count;
  while ((count = receive(file)) != 0)
    if (count < 0) wait_for(queue);
}
static void send_all(int file, const char *bytes, int64_t length) {
  while (length > 0) {
    ssize_t count = write(file, bytes, length);
    if (count < 0 && blocks()) {
      wait_for(queue);
      continue;
    }
    bytes += count;
    length -= count;
  }
}
static void end(int file) { check(shutdown(file, SHUT_WR) == 0); }
static int64_t connections(int64_t n) {
  int64_t total = 0;
  for (; total < n; total++) {
    int client, peer;
    pair(&client, &peer);
    end(client);
    read_end(peer);
    end(peer);
    read_end(client);
    check(close(peer) == 0 && close(client) == 0);
  }
  return total;
}
static int64_t messages(int client, int peer, int64_t n) {
  static const char bytes[16];
  int on = 1;
  int64_t total = 0, back = 0;
  setsockopt(client, IPPROTO_TCP, TCP_NODELAY, &on, sizeof on);
  setsockopt(peer, IPPROTO_TCP, TCP_NODELAY, &on, sizeof on);
  send_all(client, bytes, 16);
  while (n > 0) {
    int count = wait_for(queue);
    for (int i = 0; i < count; i++) {
      ssize_t length = receive(ready[i]);
      if (length <= 0) continue;
      total += length;
      if (ready[i] == peer) {
        send_all(peer, buffer, length);
      } else if ((back += length) == 16) {
        back = 0;
        if (--n > 0) send_all(client, bytes, 16);
      }
    }
  }
  return total;
}
static int64_t stream(int client, int peer, int64_t n) {
  static const char bytes[1 << 16];
  int64_t total = 0, left = n * sizeof bytes;
  bool ended = false;
  for (;;) {
    while (left > 0) {
      ssize_t sent = write(client, bytes, (left - 1) % sizeof bytes + 1);
      if (sent < 0 && blocks()) break;
      left -= sent;
    }
    if (left == 0 && !ended) {
      end(client);
      ended = true;
    }
    wait_for(queue);
    ssize_t count;
    while ((count = receive(peer)) > 0) total += count;
    if (count == 0) return total;
  }
}
int64_t run(int64_t n, char kind) {
  socklen_t size = sizeof address;
  address.sin_family = AF_INET;
  address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  queue = new_queue();
  server = prepared(socket(AF_INET, SOCK_STREAM, 0));
  check(bind(server, (struct sockaddr *)&address, sizeof address) == 0 &&
        listen(server, 128) == 0 &&
        getsockname(server, (struct sockaddr *)&address, &size) == 0);
  int64_t total;
  if (kind == 'c') {
    total = connections(n);
  } else {
    int client, peer;
    pair(&client, &peer);
    total = kind == 'm' ? messages(client, peer, n) : stream(client, peer, n);
    if (kind == 'm') {
      end(client);
      read_end(peer);
    }
    end(peer);
    read_end(client);
    check(close(peer) == 0 && close(client) == 0);
  }
  check(close(server) == 0 && close(queue) == 0);
  return total;
}
```
