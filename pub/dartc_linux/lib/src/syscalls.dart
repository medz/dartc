part of '../dartc_linux.dart';

/// A leaf that needs the kernel ABI or a machine primitive. A host can
/// import a C routine of the same name, so the caller assigns the label.
Fragment? linuxLeaf(ElfMachine machine, String name, String label) {
  final body = switch (name) {
    'pthread_mutex_trylock' => _atomic(machine, tryLock: true),
    'linux.exchange' => _atomic(machine, tryLock: false),
    'linux.clone' => _clone(machine, setsPointer: false),
    'linux.cloneWithPointer' => _clone(machine, setsPointer: true),
    'linux.endThread' => _endThread(machine),
    'linux.enter' => _enter(machine),
    'linux.startSteps' => _startSteps(machine),
    'memmove' => _bytes(machine, fill: false),
    'memset' => _bytes(machine, fill: true),
    _ => _syscalls[name]?.body(machine),
  };
  return body == null ? null : Fragment.assembled(label, body);
}

// Linux UAPI asm-generic/unistd.h (arm64) and syscall_64.tbl (x86-64).
// Arguments already occupy the kernel registers, except for the fourth
// word on x86-64. The syscall instruction itself clobbers RCX and R11.
const _syscalls = {
  'write': _Call(64, 1),
  'writev': _Call(66, 20),
  'ioctl': _Call(29, 16),
  'ppoll': _Call(73, 271, fourth: true),
  'rt_sigaction': _Call(134, 13, fourth: true),
  'sigaltstack': _Call(132, 131),
  'linux.signalReturn': _Call(139, 15),
  'mmap': _Call(222, 9, fourth: true, map: true),
  'munmap': _Call(215, 11),
  'madvise': _Call(233, 28),
  'system.terminate': _exitGroup,
  'linux.exitGroup': _exitGroup,
  'linux.exitThread': _Call(93, 60),
  'linux.getpid': _Call(172, 39),
  'linux.tgkill': _Call(131, 234),
  'system.gettid': _Call(178, 186),
  'linux.futex': _Call(98, 202, fourth: true),
  'system.protect': _protect,
  'linux.signalMask': _Call(135, 14, fourth: true),
  'linux.openAt': _Call(56, 257, fourth: true),
  'linux.read': _Call(63, 0),
  'linux.close': _Call(57, 3),
  'linux.prlimit64': _Call(261, 302, fourth: true),
  'sysinfo': _Call(179, 99),
  'sched_getaffinity': _Call(123, 204),
  'clock_gettime': _readClock,
  'linux.clock_gettime': _readClock,
};
const _readClock = _Call(113, 228);
const _exitGroup = _Call(94, 231);
const _protect = _Call(226, 10);

/// The function in the library of the kernel that `clock_gettime` of C calls.
String linuxClockName(ElfMachine machine) => switch (machine) {
  .arm64 => '__kernel_clock_gettime',
  .x64 => '__vdso_clock_gettime',
};

/// Any call of the kernel: its number and then six arguments, of which x86-64
/// passes the last on the stack.
TextSection _enter(ElfMachine machine) {
  if (machine == .arm64) {
    final a = Arm64Assembler()..mov(8, 0);
    for (var i = 0; i < 6; i++) {
      a.mov(i, i + 1);
    }
    a
      ..supervisorCall()
      ..ret();
    return a.finish().text;
  }
  const ax = X64Assembler.rax, di = X64Assembler.rdi, si = X64Assembler.rsi;
  const dx = X64Assembler.rdx, r8 = X64Assembler.r8, r9 = X64Assembler.r9;
  final a = X64Assembler()
    ..mov(ax, di)
    ..mov(di, si)
    ..mov(si, dx)
    ..mov(dx, X64Assembler.rcx)
    ..mov(X64Assembler.r10, r8)
    ..mov(r8, r9)
    ..load(r9, const Memory(X64Assembler.rsp, offset: 8))
    ..syscall()
    ..ret();
  return a.finish().text;
}

/// The child has a new stack, so it cannot return through its parent.
/// The second argument is both its initial SP and the worker record. Keep
/// the indirect entry in a register preserved across the system call.
TextSection _clone(ElfMachine machine, {required bool setsPointer}) {
  // linux/sched.h: VM, FS, FILES, SIGHAND, THREAD, SYSVSEM, PARENT_SETTID
  // and CHILD_CLEARTID, and SETTLS. The exit signal is zero for a thread.
  final flags = setsPointer ? 0x3d0f00 : 0x350f00;
  if (machine == .arm64) {
    final a = Arm64Assembler();
    final parent = CodeLabel();
    a
      ..mov(5, 0)
      ..constant(0, flags);
    if (!setsPointer) a.constant(3, 0); // TLS
    a
      ..mov(4, 2) // child_tid
      ..constant(8, 220)
      ..supervisorCall()
      ..jumpIfZero(0, parent, isZero: false)
      ..constant(Arm64Assembler.frame, 0)
      ..addSigned(0, Arm64Assembler.stack, 0)
      ..callRegister(5)
      ..constant(0, 0)
      ..constant(8, 93) // exit, just this thread
      ..supervisorCall()
      ..breakpoint()
      ..bind(parent)
      ..ret();
    return a.finish().text;
  }
  const ax = X64Assembler.rax, di = X64Assembler.rdi, bp = X64Assembler.rbp;
  final a = X64Assembler();
  const tls = X64Assembler.r8;
  final parent = CodeLabel();
  if (setsPointer) {
    a.mov(tls, X64Assembler.rcx);
  } else {
    a.constant(tls, 0);
  }
  a
    ..mov(X64Assembler.r9, di)
    ..constant(di, flags)
    ..mov(X64Assembler.r10, X64Assembler.rdx) // child_tid
    ..constant(ax, 56)
    ..syscall()
    ..test(ax, ax)
    ..jumpIf(.notEqual, parent)
    ..binary(.xor, bp, bp)
    ..mov(di, X64Assembler.rsp)
    ..callRegister(X64Assembler.r9)
    ..binary(.xor, di, di)
    ..constant(ax, 60)
    ..syscall()
    ..breakpoint()
    ..bind(parent)
    ..ret();
  return a.finish().text;
}

/// Starts a process that shares the memory and the stack of this one, so it uses
/// neither but for the steps. The parent waits until the last step ran another
/// program or one failed.
TextSection _startSteps(ElfMachine machine) {
  // linux/sched.h: VM, VFORK and SIGCHLD.
  const flags = 0x4111;
  const stepSize = 40;
  final parent = CodeLabel(), next = CodeLabel();
  if (machine == .arm64) {
    // The kernel keeps all registers but the first.
    const steps = 9, step = 10;
    final a = Arm64Assembler()
      ..mov(steps, 0)
      ..addSigned(step, 0, 8)
      ..constant(0, flags)
      ..constant(1, 0) // the same stack
      ..constant(8, 220)
      ..supervisorCall()
      ..jumpIfZero(0, parent, isZero: false)
      ..bind(next)
      ..loadPair(8, 0, step, 0)
      ..loadPair(1, 2, step, 16)
      ..load(3, step, 32)
      ..addSigned(step, step, stepSize)
      ..supervisorCall()
      ..cmpImmediate(0, 0)
      ..jumpIf(.ge, next)
      ..load(3, steps, 0)
      ..store(0, steps, 0)
      ..mov(0, 3)
      ..mov(1, steps)
      ..constant(2, 8)
      ..constant(8, 64) // write
      ..supervisorCall()
      ..constant(0, 127)
      ..constant(8, 94) // exit_group
      ..supervisorCall()
      ..breakpoint()
      ..bind(parent)
      ..ret();
    return a.finish().text;
  }
  const ax = X64Assembler.rax, di = X64Assembler.rdi, si = X64Assembler.rsi;
  const dx = X64Assembler.rdx, r10 = X64Assembler.r10;
  // The kernel keeps these two.
  const steps = X64Assembler.r8, step = X64Assembler.r9;
  final a = X64Assembler()
    ..mov(steps, di)
    ..constant(di, flags)
    ..constant(si, 0) // the same stack
    ..constant(ax, 56)
    ..mov(step, steps)
    ..syscall()
    ..test(ax, ax)
    ..jumpIf(.notEqual, parent)
    ..bind(next)
    ..load(ax, const Memory(step, offset: 8))
    ..load(di, const Memory(step, offset: 16))
    ..load(si, const Memory(step, offset: 24))
    ..load(dx, const Memory(step, offset: 32))
    ..load(r10, const Memory(step, offset: 40))
    ..binaryImmediate(.add, step, stepSize)
    ..syscall()
    ..test(ax, ax)
    ..jumpIf(.greaterOrEqual, next)
    ..load(di, const Memory(steps))
    ..store(ax, const Memory(steps))
    ..mov(si, steps)
    ..constant(dx, 8)
    ..constant(ax, 1) // write
    ..syscall()
    ..constant(di, 127)
    ..constant(ax, 231) // exit_group
    ..syscall()
    ..breakpoint()
    ..bind(parent)
    ..ret();
  return a.finish().text;
}

/// Frees the stack that it runs on, so it can only end the thread then. The
/// kernel would clear a word of the stack at the end, where another thread may
/// have memory by then, so it first forgets the word.
TextSection _endThread(ElfMachine machine) {
  if (machine == .arm64) {
    final a = Arm64Assembler()
      ..mov(2, 0)
      ..constant(0, 0)
      ..constant(8, 96) // set_tid_address
      ..supervisorCall()
      ..mov(0, 2)
      ..constant(8, 215) // munmap
      ..supervisorCall()
      ..constant(0, 0)
      ..constant(8, 93) // exit
      ..supervisorCall()
      ..breakpoint();
    return a.finish().text;
  }
  const ax = X64Assembler.rax, di = X64Assembler.rdi, dx = X64Assembler.rdx;
  final a = X64Assembler()
    ..mov(dx, di)
    ..binary(.xor, di, di)
    ..constant(ax, 218) // set_tid_address
    ..syscall()
    ..mov(di, dx)
    ..constant(ax, 11) // munmap
    ..syscall()
    ..binary(.xor, di, di)
    ..constant(ax, 60) // exit
    ..syscall()
    ..breakpoint();
  return a.finish().text;
}

/// Return the old word. A try-lock can only replace zero with one. A
/// contended acquisition leaves the state that obliges unlock to wake.
TextSection _atomic(ElfMachine machine, {required bool tryLock}) {
  if (machine == .arm64) {
    final a = Arm64Assembler();
    final again = CodeLabel(), busy = CodeLabel();
    if (tryLock) a.constant(1, 1);
    a
      ..bind(again)
      ..loadAcquireExclusive(2, 0);
    if (tryLock) a.jumpIfZero(2, busy, isZero: false);
    a
      ..storeReleaseExclusive(3, 1, 0)
      ..jumpIfZero(3, again, isZero: false)
      ..mov(0, 2)
      ..ret();
    if (tryLock) {
      a
        ..bind(busy)
        ..clearExclusive()
        ..mov(0, 2)
        ..ret();
    }
    return a.finish().text;
  }
  const ax = X64Assembler.rax, si = X64Assembler.rsi;
  const address = Memory(X64Assembler.rdi);
  final a = X64Assembler();
  if (tryLock) {
    a
      ..binary(.xor, ax, ax)
      ..constant(si, 1)
      ..compareExchange32(address, si);
  } else {
    a
      ..mov(ax, si)
      ..exchange(address, ax);
  }
  a.ret();
  return a.finish().text;
}

final class const _Call(
  final int arm64,
  final int x64, {
  final bool fourth = false,
  final bool map = false,
}) {
  TextSection body(ElfMachine machine) {
    if (machine == .arm64) {
      final a = Arm64Assembler()
        ..constant(8, arm64)
        ..supervisorCall();
      if (map) {
        // The shared page allocator expects MAP_FAILED for every errno.
        final done = CodeLabel();
        a
          ..cmpImmediate(0, -4095)
          ..jumpIf(.lo, done)
          ..constant(0, -1)
          ..bind(done);
      }
      if (this == _exitGroup) {
        a.breakpoint();
      } else {
        a.ret();
      }
      return a.finish().text;
    }
    const ax = X64Assembler.rax;
    final a = X64Assembler();
    if (fourth) a.mov(X64Assembler.r10, X64Assembler.rcx);
    a
      ..constant(ax, x64)
      ..syscall();
    if (map) {
      final done = CodeLabel();
      a
        ..binaryImmediate(.cmp, ax, -4095)
        ..jumpIf(.below, done)
        ..constant(ax, -1)
        ..bind(done);
    }
    if (this == _exitGroup) {
      a.breakpoint();
    } else {
      a.ret();
    }
    return a.finish().text;
  }
}
