part of '../linux.dart';

// The calls that programs need most. The others go through [systemCall].

int openat(int directory, Pointer<Uint8> path, int flags, int mode) =>
    systemCall(Sys.openat, directory, path.address, flags, mode);

int read(int file, Pointer<Uint8> to, int count) =>
    systemCall(Sys.read, file, to.address, count);

int write(int file, Pointer<Uint8> from, int count) =>
    systemCall(Sys.write, file, from.address, count);

int pread64(int file, Pointer<Uint8> to, int count, int at) =>
    systemCall(Sys.pread64, file, to.address, count, at);

int pwrite64(int file, Pointer<Uint8> from, int count, int at) =>
    systemCall(Sys.pwrite64, file, from.address, count, at);

int close(int file) => systemCall(Sys.close, file);

int lseek(int file, int offset, int whence) =>
    systemCall(Sys.lseek, file, offset, whence);

int ftruncate(int file, int length) => systemCall(Sys.ftruncate, file, length);

int fsync(int file) => systemCall(Sys.fsync, file);

int fdatasync(int file) => systemCall(Sys.fdatasync, file);

int statx(
  int directory,
  Pointer<Uint8> path,
  int flags,
  int mask,
  Pointer<Statx> to,
) => systemCall(Sys.statx, directory, path.address, flags, mask, to.address);

int getdents64(int file, Pointer<Uint8> to, int count) =>
    systemCall(Sys.getdents64, file, to.address, count);

int unlinkat(int directory, Pointer<Uint8> path, int flags) =>
    systemCall(Sys.unlinkat, directory, path.address, flags);

int mkdirat(int directory, Pointer<Uint8> path, int mode) =>
    systemCall(Sys.mkdirat, directory, path.address, mode);

int renameat2(
  int from,
  Pointer<Uint8> oldPath,
  int to,
  Pointer<Uint8> newPath,
  int flags,
) => systemCall(
  Sys.renameat2,
  from,
  oldPath.address,
  to,
  newPath.address,
  flags,
);

int readlinkat(
  int directory,
  Pointer<Uint8> path,
  Pointer<Uint8> to,
  int count,
) => systemCall(Sys.readlinkat, directory, path.address, to.address, count);

int ioctl(int file, int request, int argument) =>
    systemCall(Sys.ioctl, file, request, argument);

int fcntl(int file, int command, int argument) =>
    systemCall(Sys.fcntl, file, command, argument);

int dup3(int from, int to, int flags) => systemCall(Sys.dup3, from, to, flags);

int pipe2(Pointer<Int32> files, int flags) =>
    systemCall(Sys.pipe2, files.address, flags);

/// Where the memory is, or a negated error. Few programs say where to put it:
/// `nullptr` leaves that to the kernel.
int mmap(
  Pointer address,
  int length,
  int protection,
  int flags,
  int file,
  int offset,
) => systemCall(
  Sys.mmap,
  address.address,
  length,
  protection,
  flags,
  file,
  offset,
);

int mprotect(Pointer address, int length, int protection) =>
    systemCall(Sys.mprotect, address.address, length, protection);

int munmap(Pointer address, int length) =>
    systemCall(Sys.munmap, address.address, length);

int madvise(Pointer address, int length, int advice) =>
    systemCall(Sys.madvise, address.address, length, advice);

int mremap(
  Pointer address,
  int length,
  int newLength,
  int flags,
  Pointer newAddress,
) => systemCall(
  Sys.mremap,
  address.address,
  length,
  newLength,
  flags,
  newAddress.address,
);

int socket(int family, int type, int protocol) =>
    systemCall(Sys.socket, family, type, protocol);

int bind(int socket, Pointer address, int length) =>
    systemCall(Sys.bind, socket, address.address, length);

int listen(int socket, int backlog) => systemCall(Sys.listen, socket, backlog);

int accept4(int socket, Pointer address, Pointer<Uint32> length, int flags) =>
    systemCall(Sys.accept4, socket, address.address, length.address, flags);

int connect(int socket, Pointer address, int length) =>
    systemCall(Sys.connect, socket, address.address, length);

int getsockname(int socket, Pointer address, Pointer<Uint32> length) =>
    systemCall(Sys.getsockname, socket, address.address, length.address);

int sendto(
  int socket,
  Pointer<Uint8> from,
  int count,
  int flags,
  Pointer address,
  int length,
) => systemCall(
  Sys.sendto,
  socket,
  from.address,
  count,
  flags,
  address.address,
  length,
);

int recvfrom(
  int socket,
  Pointer<Uint8> to,
  int count,
  int flags,
  Pointer address,
  Pointer<Uint32> length,
) => systemCall(
  Sys.recvfrom,
  socket,
  to.address,
  count,
  flags,
  address.address,
  length.address,
);

int setsockopt(int socket, int level, int option, Pointer value, int length) =>
    systemCall(Sys.setsockopt, socket, level, option, value.address, length);

int getsockopt(
  int socket,
  int level,
  int option,
  Pointer value,
  Pointer<Uint32> length,
) => systemCall(
  Sys.getsockopt,
  socket,
  level,
  option,
  value.address,
  length.address,
);

int shutdown(int socket, int how) => systemCall(Sys.shutdown, socket, how);

int epoll_create1(int flags) => systemCall(Sys.epoll_create1, flags);

int epoll_ctl(int poller, int operation, int file, Pointer<EpollEvent> event) =>
    systemCall(Sys.epoll_ctl, poller, operation, file, event.address);

int epoll_pwait(
  int poller,
  Pointer<EpollEvent> events,
  int count,
  int timeout,
  Pointer<Uint64> mask,
  int maskBytes,
) => systemCall(
  Sys.epoll_pwait,
  poller,
  events.address,
  count,
  timeout,
  mask.address,
  maskBytes,
);

int eventfd2(int start, int flags) => systemCall(Sys.eventfd2, start, flags);

int signalfd4(int file, Pointer<Uint64> mask, int maskBytes, int flags) =>
    systemCall(Sys.signalfd4, file, mask.address, maskBytes, flags);

int timerfd_create(int clock, int flags) =>
    systemCall(Sys.timerfd_create, clock, flags);

int timerfd_settime(
  int timer,
  int flags,
  Pointer<Itimerspec> to,
  Pointer<Itimerspec> before,
) => systemCall(Sys.timerfd_settime, timer, flags, to.address, before.address);

int rt_sigprocmask(
  int how,
  Pointer<Uint64> mask,
  Pointer<Uint64> before,
  int maskBytes,
) => systemCall(
  Sys.rt_sigprocmask,
  how,
  mask.address,
  before.address,
  maskBytes,
);

int clock_gettime(int clock, Pointer<Timespec> to) =>
    systemCall(Sys.clock_gettime, clock, to.address);

int clock_nanosleep(
  int clock,
  int flags,
  Pointer<Timespec> time,
  Pointer<Timespec> rest,
) => systemCall(Sys.clock_nanosleep, clock, flags, time.address, rest.address);

int getrandom(Pointer<Uint8> to, int count, int flags) =>
    systemCall(Sys.getrandom, to.address, count, flags);

int memfd_create(Pointer<Uint8> name, int flags) =>
    systemCall(Sys.memfd_create, name.address, flags);

int getpid() => systemCall(Sys.getpid);

int gettid() => systemCall(Sys.gettid);

int kill(int process, int signal) => systemCall(Sys.kill, process, signal);

int exit_group(int status) => systemCall(Sys.exit_group, status);

int futex(
  Pointer<Uint32> word,
  int operation,
  int value,
  Pointer<Timespec> timeout,
  Pointer<Uint32> other,
  int value3,
) => systemCall(
  Sys.futex,
  word.address,
  operation,
  value,
  timeout.address,
  other.address,
  value3,
);

int sched_getaffinity(int thread, int bytes, Pointer<Uint64> mask) =>
    systemCall(Sys.sched_getaffinity, thread, bytes, mask.address);

int wait4(int process, Pointer<Int32> status, int options, Pointer usage) =>
    systemCall(Sys.wait4, process, status.address, options, usage.address);
