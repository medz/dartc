part of '../dartc_linux.dart';

/// glibc's PTHREAD_MUTEX_INITIALIZER is all zero.
Uint8List linuxMutex(ElfMachine machine) =>
    Uint8List(machine == .arm64 ? 48 : 40);

/// glibc's PTHREAD_RECURSIVE_MUTEX_INITIALIZER_NP. Both ABIs put the
/// mutex kind at byte 16.
Uint8List linuxRecursiveMutex(ElfMachine machine) =>
    Uint8List(machine == .arm64 ? 48 : 40)..[16] = 1;

/// Builds a Linux executable.
///
/// The entry passes the kernel's argc and argv to [main]. Only a command with
/// imports takes a finalizer from the dynamic loader. With [namesFunctions],
/// profilers find the name of every function. Each thread has [threadBytes] of
/// its own, which start with zero, if the command has imports.
ByteImage linkLinuxCommand(
  NativeObject code,
  ElfMachine machine, {
  required String main,
  required bool namesFunctions,
  int threadBytes = 0,
  OverlayOutput? overlays,
}) {
  final init = _Entry(code, main);
  final image = code
      .including([
        Fragment.assembled(init.start, init.assemble(machine)),
      ], imports: init.hosted ? const [_libcStart] : const [])
      .forEntry(init.start);
  final result = _ElfImage(
    image,
    machine,
    .glibc,
    entry: init.start,
    initialization: init.hosted ? null : init,
    namesFunctions: namesFunctions,
    threadBytes: threadBytes,
  );
  overlays?.call(image, image.linkedOverlays(result.addresses));
  return result.build();
}

const _libcStart = '__libc_start_main';

void _keepArmStack(Arm64Assembler a) => a
  ..address(1, _linuxStack)
  ..addSigned(2, Arm64Assembler.stack, 0)
  ..store(2, 1, 0);

TextSection _armStart(String main, {required bool keepsStack}) {
  const sp = Arm64Assembler.stack;
  final a = Arm64Assembler();
  if (keepsStack) _keepArmStack(a);
  a
    ..constant(Arm64Assembler.frame, 0)
    ..constant(30, 0)
    ..mov(5, 0)
    ..load(1, sp, 0)
    ..addSigned(2, sp, 8)
    ..addSigned(6, sp, 0)
    ..address(0, main)
    ..constant(3, 0)
    ..constant(4, 0)
    ..call(_libcStart)
    ..breakpoint();
  return a.finish().text;
}

TextSection _x64Start(String main, {required bool keepsStack}) {
  const sp = X64Assembler.rsp, fp = X64Assembler.rbp;
  const cx = X64Assembler.rcx, dx = X64Assembler.rdx, r8 = X64Assembler.r8;
  final a = X64Assembler();
  if (keepsStack) a.store(sp, const Memory.relative(_linuxStack));
  a
    ..binary(.xor, fp, fp)
    ..mov(X64Assembler.r9, dx)
    ..pop(X64Assembler.rsi)
    ..mov(dx, sp)
    ..binaryImmediate(.and, sp, -16)
    ..push(X64Assembler.rax)
    ..push(sp) // The seventh argument is the stack end.
    ..binary(.xor, r8, r8)
    ..binary(.xor, cx, cx)
    ..lea(X64Assembler.rdi, Memory.relative(main))
    ..call(_libcStart)
    ..breakpoint();
  return a.finish().text;
}
