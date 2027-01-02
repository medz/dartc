@Tags(['native'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  late Directory work;
  setUp(() {
    work = Directory.systemTemp.createTempSync('dartc-kernel-');
    addTearDown(() => work.deleteSync(recursive: true));
  });

  Future<String> built(String source) {
    File('${work.path}/main.dart').writeAsStringSync('$_imports$source');
    return buildByCommand('${work.path}/main.dart');
  }

  for (final (code, place) in [
    ('print(linux.getpid());', '5:21'),
    ('linux.systemCall(linux.Sys.getpid);', '5:15'),
    ('if (!Platform.isLinux) linux.close(3);', '5:38'),
    ('save();', '6:16'),
    ('final close = linux.close; close(3);', '5:29'),
    ('print([3].map(linux.close));', '5:29'),
  ]) {
    test('a program for another system is refused $code', () async {
      final isHeapless = code == 'save();';
      final source = File('${work.path}/main.dart')
        ..writeAsStringSync(
          '$_imports${isHeapless ? '@heapless\nvoid save() => linux.close(3);\n' : ''}'
          '${isHeapless ? '@heapless ' : ''}void main() { $code }\n',
        );
      for (final system in ['macos-arm64', 'windows-x64']) {
        final result = await command([
          ...['build', source.path, '--target=$system'],
          ...['-o', '${work.path}/out'],
        ]);
        expect(result.code, 1);
        expect(result.errors, contains(place));
        expect(result.errors, contains('only a program for Linux can call'));
      }
    });
  }

  test('a program for another system has nothing of what it skips', () async {
    final source = File('${work.path}/main.dart');
    for (final text in [
      '@heapless void main() { if (Platform.isLinux) linux.close(3); }',
      '''
int id() => linux.getpid();
void main() {
  print(linux.O_DIRECT + linux.O_CREAT + linux.Sys.read);
  if (Platform.isLinux && linux.getpid() > 0) print(id());
  print(Platform.isLinux ? linux.getpid : 0);
  if (Platform.isLinux) print([3].map(linux.close));
  if (!Platform.isLinux) return;
  print(linux.getpid());
}
''',
    ]) {
      source.writeAsStringSync('$_imports$text');
      for (final system in ['macos-arm64', 'windows-x64', 'linux-arm64']) {
        final result = await command([
          ...['build', source.path, '--target=$system'],
          ...['-o', '${work.path}/out'],
        ]);
        expect((result.code, result.errors), (0, ''), reason: system);
      }
    }
  });

  if (!Platform.isLinux) return;

  test('the kernel writes a file for a program without a runtime', () async {
    final file = File('${work.path}/written');
    final program = await built('''
@heapless
int save(Slice<Uint8> path, Slice<Uint8> bytes) {
  final file = linux.openat(
    linux.AT_FDCWD,
    path.start,
    linux.O_WRONLY | linux.O_CREAT | linux.O_TRUNC,
    0x1a4,
  );
  if (file < 0) return file;
  final written = linux.write(file, bytes.start, bytes.length);
  linux.close(file);
  return written;
}

@heapless
void main() {
  linux.exit_group(save(text('${file.path}'), text('by the kernel')));
}
''');
    expect((await runTestProgram(program))!.exitCode, 13);
    expect(file.readAsStringSync(), 'by the kernel');
    expect(File(program).lengthSync(), lessThan(1100));
  });

  test('a server without a runtime answers many', () async {
    final program = await built(_server);
    expect(File(program).lengthSync(), lessThan(2500));
    final server = await Process.start(program, const []);
    addTearDown(() => server.kill(ProcessSignal.sigkill));
    final errors = server.stderr.transform(utf8.decoder).join();
    // The address that the server has, as the kernel gives it.
    final address = await server.stdout.first;
    final port = address[2] << 8 | address[3];
    final sent = [for (var i = 0; i < 20000; i++) i & 0xff];
    Future<List<int>> ask() async {
      final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
      // The server does not wait for who is slow, so each part comes back first.
      final parts = <int>[];
      final all = socket.listen(parts.addAll).asFuture<void>();
      for (var from = 0; from < sent.length; from += 1000) {
        socket.add(sent.sublist(from, from + 1000));
        await socket.flush();
      }
      await socket.close();
      await all;
      return parts;
    }

    expect(await Future.wait([for (var i = 0; i < 20; i++) ask()]), [
      for (var i = 0; i < 20; i++) sent,
    ]);
    expect(server.kill(ProcessSignal.sigkill), isTrue);
    expect(await errors, '');
  });

  test('the calls, constants and structs are those of the kernel', () async {
    File('${work.path}/file').writeAsStringSync('0123456789');
    Link('${work.path}/link').createSync('file');
    final program = await built(_uses);
    final result = await runTestProgram(program, workingDirectory: work.path);
    expect((result!.stdout, result.stderr, result.exitCode), (_told, '', 0));
  });
}

const _imports = '''
import 'dart:ffi';
import 'dart:io' show FileStat, Platform, Process, exit, pid;
import 'dartc:linux' as linux;
import 'dartc:memory';
''';

/// Sends back what comes, after it told its own address.
const _server = '''
@heapless
int listen() {
  final server = linux.socket(
    linux.AF_INET,
    linux.SOCK_STREAM | linux.SOCK_NONBLOCK | linux.SOCK_CLOEXEC,
    0,
  );
  final address = stack<linux.SockaddrIn>()..clear();
  address.ref
    ..sin_family = linux.AF_INET
    ..sin_addr = 0x0100007f;
  final bound = linux.bind(server, address, sizeOf<linux.SockaddrIn>());
  if (bound < 0) return bound;
  final listens = linux.listen(server, linux.SOMAXCONN);
  if (listens < 0) return listens;
  final length = stack<Uint32>()..value = sizeOf<linux.SockaddrIn>();
  linux.getsockname(server, address, length);
  linux.write(1, address.cast(), length.value);
  return server;
}

@heapless
int watch(int poller, int file) {
  final event = stack<linux.EpollEvent>();
  event.ref
    ..events = linux.EPOLLIN
    ..data = file;
  return linux.epoll_ctl(poller, linux.EPOLL_CTL_ADD, file, event);
}

@Static(1 << 16)
external Pointer<Uint8> get buffer;

/// Gives whether the client is still there.
@heapless
bool serve(int client) {
  while (true) {
    final count = linux.read(client, buffer, 1 << 16);
    if (count == -linux.EAGAIN) return true;
    if (count <= 0) return false;
    final sent =
        linux.sendto(client, buffer, count, linux.MSG_NOSIGNAL, nullptr, 0);
    if (sent != count) return false;
  }
}

@heapless
void main() {
  final server = listen();
  if (server < 0) linux.exit_group(-server);
  final poller = linux.epoll_create1(linux.EPOLL_CLOEXEC);
  watch(poller, server);
  final events = stack<linux.EpollEvent>(8);
  while (true) {
    final count = linux.epoll_pwait(poller, events, 8, -1, nullptr, 8);
    for (var i = 0; i < count; i++) {
      final file = events[i].data;
      if (file != server) {
        if (!serve(file)) linux.close(file);
        continue;
      }
      final client = linux.accept4(
        server,
        nullptr,
        nullptr,
        linux.SOCK_NONBLOCK | linux.SOCK_CLOEXEC,
      );
      if (client >= 0) watch(poller, client);
    }
  }
}
''';

/// Uses calls of each kind, above all those whose numbers, constants or structs
/// differ between processors.
const _uses = r'''
const here = linux.AT_FDCWD;
final file = text('file'), link = text('link'), dot = text('.');

int open(Slice<Uint8> path, int flags) =>
    linux.openat(here, path.start, flags, 0x180);

void files() {
  print('kinds');
  print(open(text('absent'), linux.O_RDONLY) == -linux.ENOENT);
  print(open(file, linux.O_DIRECTORY) == -linux.ENOTDIR);
  print(open(link, linux.O_NOFOLLOW) == -linux.ELOOP);
  print(open(dot, linux.O_DIRECTORY | linux.O_NOFOLLOW) > 2);
  final hidden = open(dot, linux.O_TMPFILE | linux.O_RDWR);
  // Some file systems have no such files.
  print(hidden > 2 || hidden == -linux.EOPNOTSUPP);

  print('bytes');
  final one = open(file, linux.O_RDWR | linux.O_CLOEXEC);
  final bytes = memory<Uint8>(4096);
  print((linux.pread64(one, bytes, 4, 6), bytes[0]));
  print(linux.pwrite64(one, text('abc').start, 3, 20));
  print(linux.lseek(one, 0, linux.SEEK_END));
  print(linux.ftruncate(one, 12));
  print((linux.fsync(one), linux.fdatasync(one)));
  print(linux.fcntl(one, linux.F_GETFD, 0) == linux.FD_CLOEXEC);
  print(linux.fcntl(one, linux.F_GETFL, 0) & linux.O_ACCMODE == linux.O_RDWR);

  print('status');
  final status = memory<linux.Statx>(1);
  const all = linux.STATX_BASIC_STATS;
  print(linux.statx(here, file.start, 0, all, status));
  final about = FileStat.statSync('file'), now = status.ref;
  print((now.stx_size, now.stx_nlink, now.stx_mode == about.mode));
  print(now.stx_mode & linux.S_IFMT == linux.S_IFREG);
  final changed = about.modified.millisecondsSinceEpoch ~/ 1000;
  print(now.stx_mtime.tv_sec == changed);

  print('names');
  print(linux.mkdirat(here, text('made').start, 0x1c0));
  final moved = text('made/moved').start;
  print(linux.renameat2(here, file.start, here, moved, 0));
  print(linux.readlinkat(here, link.start, bytes, 4096));
  final made = open(text('made'), linux.O_DIRECTORY);
  print(linux.getdents64(made, bytes, 4096));
  print(linux.unlinkat(here, moved, 0));
  print(linux.unlinkat(here, text('made').start, linux.AT_REMOVEDIR));
}

void events() {
  print('events');
  print(sizeOf<linux.EpollEvent>() == (Abi.current() == .linuxX64 ? 12 : 16));
  final poller = linux.epoll_create1(0);
  final counter = linux.eventfd2(3, linux.EFD_NONBLOCK);
  final timer = linux.timerfd_create(linux.CLOCK_MONOTONIC, 0);
  final signals = memory<Uint64>(1)..value = 1 << linux.SIGUSR1 - 1;
  final before = memory<Uint64>(1);
  print(linux.rt_sigprocmask(linux.SIG_BLOCK, signals, before, 8));
  final signal = linux.signalfd4(-1, signals, 8, linux.SFD_CLOEXEC);
  final due = memory<linux.Itimerspec>(1)..clear();
  due.ref.it_value.tv_nsec = 1000000;
  print(linux.timerfd_settime(timer, 0, due, nullptr));
  linux.systemCall(linux.Sys.tgkill, pid, linux.gettid(), linux.SIGUSR1);

  final event = memory<linux.EpollEvent>(4);
  for (final (number, file) in [counter, timer, signal].indexed) {
    event.ref
      ..events = linux.EPOLLIN | linux.EPOLLONESHOT
      ..data = number + 1 << 40;
    print(linux.epoll_ctl(poller, linux.EPOLL_CTL_ADD, file, event));
  }
  final found = <int>{};
  while (found.length < 3) {
    final count = linux.epoll_pwait(poller, event, 4, 10000, nullptr, 8);
    if (count <= 0) exit(1);
    for (var i = 0; i < count; i++) {
      if (event[i].events == linux.EPOLLIN) found.add(event[i].data >> 40);
    }
  }
  print((found.toList()..sort()));

  final value = memory<Uint64>(1);
  print((linux.read(counter, value.cast(), 8), value.value));
  print(linux.read(counter, value.cast(), 8) == -linux.EAGAIN);
  print((linux.read(timer, value.cast(), 8), value.value));
  final told = memory<linux.SignalfdSiginfo>(1);
  print(linux.read(signal, told.cast(), 128));
  print((told.ref.ssi_signo == linux.SIGUSR1, told.ref.ssi_pid == pid));
  linux.rt_sigprocmask(linux.SIG_SETMASK, before, nullptr, 8);
}

void memories() {
  print('memory');
  final at = linux.mmap(
    nullptr,
    1 << 20,
    linux.PROT_READ | linux.PROT_WRITE,
    linux.MAP_PRIVATE | linux.MAP_ANONYMOUS,
    -1,
    0,
  );
  final pages = Pointer<Uint8>.fromAddress(at)..value = 7;
  print(linux.mprotect(pages, 1 << 16, linux.PROT_READ));
  print(linux.getrandom(pages, 8, 0) == -linux.EFAULT);
  linux.mprotect(pages, 1 << 16, linux.PROT_READ | linux.PROT_WRITE);
  final more = linux.mremap(
    pages,
    1 << 20,
    1 << 21,
    linux.MREMAP_MAYMOVE,
    nullptr,
  );
  final moved = Pointer<Uint8>.fromAddress(more);
  print(moved.value);
  print(linux.madvise(moved, 1 << 21, linux.MADV_DONTNEED));
  print((moved.value, linux.munmap(moved, 1 << 21)));
  final shared = linux.memfd_create(text('shared').start, linux.MFD_CLOEXEC);
  print(linux.write(shared, text('abc').start, 3));
}

void sockets() {
  print('sockets');
  final place = memory<linux.SockaddrIn6>(1)..clear();
  final length = memory<Uint32>(1), on = memory<Int32>(1)..value = 1;
  final local = memory<linux.SockaddrUn>(1)..clear();
  // A name that starts with zero is in no directory.
  local.ref.sun_family = linux.AF_UNIX;
  for (var i = 1; i < 9; i++) {
    local.ref.sun_path[i] = pid >> 4 * (i - 1) & 15 | 64;
  }
  const kind = linux.SOCK_STREAM | linux.SOCK_CLOEXEC;
  final server = linux.socket(linux.AF_UNIX, kind, 0);
  print(linux.setsockopt(
    server, linux.SOL_SOCKET, linux.SO_REUSEADDR, on, 4));
  print((linux.bind(server, local, 11), linux.listen(server, 8)));
  final client = linux.socket(linux.AF_UNIX, kind, 0);
  print(linux.connect(client, local, 11));
  final other = linux.accept4(server, nullptr, nullptr, 0);
  print(linux.sendto(other, text('hi').start, 2, 0, nullptr, 0));
  final bytes = memory<Uint8>(16);
  print((linux.recvfrom(client, bytes, 16, 0, nullptr, nullptr), bytes[1]));
  print(linux.shutdown(other, linux.SHUT_RDWR));
  print(linux.sendto(
    client, bytes, 1, linux.MSG_NOSIGNAL, nullptr, 0) == -linux.EPIPE);
  length.value = 4;
  linux.getsockopt(client, linux.SOL_SOCKET, linux.SO_TYPE, on, length);
  print(on.value == linux.SOCK_STREAM);
  print(sizeOf<linux.SockaddrIn6>());
  place.ref.sin6_addr[15] = 1;
  print(place.cast<Uint8>()[23]);
}

Future<void> processes() async {
  print('processes');
  print((linux.getpid() == pid, linux.gettid() > 0));
  final word = memory<Uint32>(1)..value = 5;
  final wait = memory<linux.Timespec>(1)..clear();
  const own = linux.FUTEX_PRIVATE_FLAG;
  int futex(int operation, int value) =>
      linux.futex(word, operation | own, value, wait, nullptr, 0);
  print(futex(linux.FUTEX_WAIT, 4) == -linux.EAGAIN);
  print(futex(linux.FUTEX_WAIT, 5) == -linux.ETIMEDOUT);
  final time = memory<linux.Timespec>(1);
  print(linux.clock_gettime(linux.CLOCK_REALTIME, time));
  print(time.ref.tv_sec > 1700000000);
  print(linux.clock_nanosleep(linux.CLOCK_MONOTONIC, 0, wait, nullptr));
  final set = memory<Uint64>(16);
  print(linux.sched_getaffinity(0, 128, set) > 0);
  final pair = memory<Int32>(2);
  print(linux.pipe2(pair, linux.O_CLOEXEC | linux.O_NONBLOCK));
  print(linux.read(pair[0], set.cast(), 1) == -linux.EAGAIN);
  // More than fits, and more than there is.
  final much = memory<Uint8>(1 << 21);
  final part = linux.write(pair[1], much, 1 << 21);
  print(part > 0 && part < 1 << 21);
  print(linux.write(pair[1], much, 1) == -linux.EAGAIN);
  print(linux.read(pair[0], much, 1 << 21) == part);
  print((linux.write(pair[1], much, 3), linux.read(pair[0], much, 9)));
  print(linux.dup3(pair[0], pair[1], 0) == pair[1]);
  print(linux.ioctl(pair[0], 0x5401, set.address) == -linux.ENOTTY);
  final child = await Process.start('sleep', ['100']);
  print(linux.kill(child.pid, linux.SIGKILL));
  print(await child.exitCode == -linux.SIGKILL);
  final absent = linux.wait4(pid, nullptr, linux.WNOHANG, nullptr);
  print(absent == -linux.ECHILD);
}

void layouts() {
  print('layouts');
  print((
    sizeOf<linux.Timespec>(),
    sizeOf<linux.Itimerspec>(),
    sizeOf<linux.SockaddrIn>(),
    sizeOf<linux.SockaddrIn6>(),
    sizeOf<linux.SockaddrUn>(),
    sizeOf<linux.SignalfdSiginfo>(),
    sizeOf<linux.StatxTimestamp>(),
    sizeOf<linux.Statx>(),
  ));
}

Future<void> main() async {
  layouts();
  files();
  events();
  memories();
  sockets();
  await processes();
}
''';

const _told = '''
layouts
(16, 32, 16, 28, 110, 128, 16, 256)
kinds
true
true
true
true
true
bytes
(4, 54)
3
23
0
(0, 0)
true
true
status
0
(12, 1, true)
true
true
names
0
0
4
80
0
0
events
true
0
0
0
0
0
[1, 2, 3]
(8, 3)
true
(8, 1)
128
(true, true)
memory
0
true
7
0
(0, 0)
3
sockets
0
(0, 0)
0
2
(2, 105)
0
true
true
28
1
processes
(true, true)
true
true
0
true
0
true
0
true
true
true
true
(3, 3)
true
true
0
true
true
''';
