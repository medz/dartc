part of '../dartc_linux.dart';

/// A leaf that needs the kernel ABI or a machine primitive. A host can
/// import a C routine of the same name, so the caller assigns the label.
Fragment? linuxLeaf(ElfMachine machine, String name, String label) {
  final body = switch (name) {
    'abort' => _abort(machine),
    'pthread_mutex_trylock' => _atomic(machine, tryLock: true),
    'linux.exchange' => _atomic(machine, tryLock: false),
    'linux.acquire' => _acquire(machine),
    'linux.clone' => _clone(machine),
    'memcpy' => _bytes(machine, fill: false),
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
  'mmap': _Call(222, 9, fourth: true, map: true),
  'munmap': _Call(215, 11),
  'linux.terminate': _exitGroup,
  'linux.exitGroup': _exitGroup,
  'linux.futex': _Call(98, 202, fourth: true),
  'linux.protect': _protect,
  'linux.signalMask': _Call(135, 14, fourth: true),
  'linux.openAt': _Call(56, 257, fourth: true),
  'linux.read': _Call(63, 0),
  'linux.close': _Call(57, 3),
  'linux.prlimit64': _Call(261, 302, fourth: true),
  'sysinfo': _Call(179, 99),
  'sched_getaffinity': _Call(123, 204),
  'clock_gettime': _Call(113, 228),
};
const _exitGroup = _Call(94, 231);
const _protect = _Call(226, 10);

/// The child has a new stack, so it cannot return through its parent.
/// The second argument is both its initial SP and the worker record. Keep
/// the indirect entry in a register preserved across the system call.
TextSection _clone(ElfMachine machine) {
  // linux/sched.h: VM, FS, FILES, SIGHAND, THREAD, SYSVSEM, PARENT_SETTID
  // and CHILD_CLEARTID. The exit signal is zero for a thread.
  const flags = 0x350f00;
  if (machine == .arm64) {
    final a = Arm64Assembler();
    final parent = a.label();
    a
      ..mov(5, 0)
      ..constant(0, flags)
      ..constant(3, 0) // TLS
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
  final parent = a.label();
  a
    ..mov(X64Assembler.r9, di)
    ..constant(di, flags)
    ..mov(X64Assembler.r10, X64Assembler.rdx) // child_tid
    ..constant(X64Assembler.r8, 0) // TLS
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

/// Return the old word. A try-lock can only replace zero with one. A
/// contended acquisition leaves the state that obliges unlock to wake.
TextSection _atomic(ElfMachine machine, {required bool tryLock}) {
  if (machine == .arm64) {
    final a = Arm64Assembler();
    final again = a.label(), busy = a.label();
    if (tryLock) a.constant(1, 1);
    a
      ..bind(again)
      ..loadAcquire32(2, 0, exclusive: true);
    if (tryLock) a.jumpIfZero(2, busy, isZero: false);
    a
      ..storeReleaseExclusive32(3, 1, 0)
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
      ..exchange32(address, ax);
  }
  a.ret();
  return a.finish().text;
}

/// Return the first integer argument when the export lock is free. The
/// acquire load is the entire ordering point for this read-only operation.
/// Otherwise tail-call [wait] with the same argument and return address.
Fragment linuxPublishWord(
  ElfMachine machine, {
  required String name,
  required String lock,
  required String wait,
}) {
  if (machine == .arm64) {
    final a = Arm64Assembler();
    final busy = a.label();
    a
      ..address(16, lock)
      ..loadAcquire32(17, 16)
      ..jumpIfZero(17, busy, isZero: false)
      ..ret()
      ..bind(busy)
      ..tailCall(wait);
    return Fragment.assembled(name, a.finish().text);
  }
  // An aligned 32-bit load has acquire ordering on x86-64.
  const ax = X64Assembler.rax;
  final a = X64Assembler();
  final busy = a.label();
  a
    ..loadWidth(.u32, ax, Memory.relative(lock))
    ..test(ax, ax)
    ..jumpIf(.notEqual, busy)
    ..mov(ax, X64Assembler.rdi)
    ..ret()
    ..bind(busy)
    ..tailCall(wait);
  return Fragment.assembled(name, a.finish().text);
}

TextSection _acquire(ElfMachine machine) {
  if (machine == .arm64) {
    final a = Arm64Assembler()
      ..loadAcquire32(0, 0)
      ..ret();
    return a.finish().text;
  }
  final a = X64Assembler()
    ..loadWidth(.u32, X64Assembler.rax, Memory(X64Assembler.rdi))
    ..ret();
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
        final done = a.label();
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
      final done = a.label();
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

/// Allocation or an unrecoverable synchronization failure is fatal to the
/// process. If a host blocks or handles SIGABRT, never resume the failed call.
TextSection _abort(ElfMachine machine) {
  const sigabrt = 6;
  if (machine == .arm64) {
    final a = Arm64Assembler()
      ..constant(8, 178) // gettid
      ..supervisorCall()
      ..mov(1, 0)
      ..constant(8, 172) // getpid
      ..supervisorCall()
      ..constant(2, sigabrt)
      ..constant(8, 131) // tgkill
      ..supervisorCall()
      ..constant(0, 128 + sigabrt)
      ..constant(8, _exitGroup.arm64)
      ..supervisorCall()
      ..breakpoint();
    return a.finish().text;
  }
  const ax = X64Assembler.rax, di = X64Assembler.rdi;
  final a = X64Assembler()
    ..constant(ax, 186) // gettid
    ..syscall()
    ..mov(X64Assembler.rsi, ax)
    ..constant(ax, 39) // getpid
    ..syscall()
    ..mov(di, ax)
    ..constant(X64Assembler.rdx, sigabrt)
    ..constant(ax, 234) // tgkill
    ..syscall()
    ..constant(di, 128 + sigabrt)
    ..constant(ax, _exitGroup.x64)
    ..syscall()
    ..breakpoint();
  return a.finish().text;
}
