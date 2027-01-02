/// The kernel of Linux itself: its system calls, without the library of C. This
/// is an experiment: a later version may change it.
///
/// Names, parameters and results are those of the kernel, so its manual and
/// what is written for C apply. Nothing checks them, as in C. The names are
/// short, so import them with a prefix:
///
/// ```dart
/// import 'dartc:linux' as linux;
/// import 'dartc:memory';
///
/// @heapless
/// int save(Slice<Uint8> path, Slice<Uint8> bytes) {
///   final file = linux.openat(
///     linux.AT_FDCWD,
///     path.start,
///     linux.O_WRONLY | linux.O_CREAT | linux.O_TRUNC,
///     0x1a4,
///   );
///   if (file < 0) return file;
///   final written = linux.write(file, bytes.start, bytes.length);
///   linux.close(file);
///   return written;
/// }
/// ```
///
/// A call that fails gives the error negated, between -4095 and -1, and throws
/// nothing: `-linux.EAGAIN` where C has -1 and `EAGAIN` in `errno`. Nor does
/// anything start a call again that a signal interrupted, which gives
/// `-linux.EINTR`. To throw, use `OSError` of `dart:io`:
/// `if (file < 0) throw OSError('openat', -file)`.
///
/// What [read] and [write] give can be less than they were asked for, and is no
/// error then. The rest takes another call.
///
/// The [manual](https://man7.org/linux/man-pages/dir_section_2.html) has the
/// functions of C. The section "C library/kernel differences" of a page says
/// where a call of the kernel is another, as `getpriority` is. The one call here
/// with other negative results is [fcntl], whose [F_GETOWN] gives the number of
/// a group of processes negated.
///
/// Only programs for Linux can have a call. In one for other systems too, make
/// it where a condition asks for `Platform.isLinux` itself, and nothing of it is
/// left elsewhere. Constants and [Sys] are there for every system.
/// Android ends an app that makes some of the calls.
///
/// Calls without a function here go through [systemCall] and [Sys]. Some are no
/// functions at all, and cannot be made with it: `vfork`, `clone` with another
/// stack, and `rt_sigreturn`.
///
/// What the rest of a program relies on is in reach too:
///
/// - Leave the handlers of [SIGSEGV] and [SIGBUS] and the stack for signals as
///   they are. They tell when a stack is used up.
/// - [write] to a connection that the other side closed ends a program with
///   [SIGPIPE] if it has no runtime. Use [sendto] with [MSG_NOSIGNAL].
/// - Close no file that something else opened. `dart:io` waits for events with
///   some.
/// - Have [wait4] wait for one process that you started. With -1 it also takes
///   the exit codes of those from `dart:io`.
/// - `setresuid`, `unshare`, `seccomp` and [rt_sigprocmask] are for the thread
///   that calls, and those it starts later. Isolates from before keep what they
///   had, so give up rights before there are any.
/// - A call that waits holds its whole isolate, which only then can be killed.
/// - Change and give back only memory that [mmap] gave you, or `Pages` of
///   `dartc:memory`. After `fork` a process can only run another program.
library;

import 'dart:ffi';

import 'package:dartc_libraries/primitives.dart' show isArm64, systemCall;
import 'package:dartc_libraries/system/epoll_event.dart'
    if (dartc.arm64) 'package:dartc_libraries/system/epoll_event_arm64.dart';
import 'package:dartc_libraries/system/linux_calls.dart';

export 'package:dartc_libraries/primitives.dart' show systemCall;
export 'package:dartc_libraries/system/epoll_event.dart'
    if (dartc.arm64) 'package:dartc_libraries/system/epoll_event_arm64.dart';
export 'package:dartc_libraries/system/linux_calls.dart' show Sys;

part 'linux/calls.dart';
part 'linux/constants.dart';
part 'linux/structs.dart';
