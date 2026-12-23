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
/// [entry] receives the initial stack and optional exit callback after
/// relocation. Use [linkLinuxCommand] for a returning main function.
/// With [namesFunctions], profilers find the name of every function.
ByteImage linkElf(
  NativeObject code,
  ElfMachine machine, {
  required String entry,
  bool namesFunctions = false,
}) => _executable(
  code.forEntry(entry),
  machine,
  entry,
  namesFunctions,
  raw: true,
);

/// Both entries pass the kernel's argc and argv to [main]. Only a hosted
/// command takes a finalizer from the dynamic loader.
ByteImage linkLinuxCommand(
  NativeObject code,
  ElfMachine machine, {
  required String main,
  required bool namesFunctions,
  OverlayOutput? overlays,
}) => _executable(
  code,
  machine,
  main,
  namesFunctions,
  raw: false,
  overlays: overlays,
);

ByteImage _executable(
  NativeObject code,
  ElfMachine machine,
  String target,
  bool namesFunctions, {
  required bool raw,
  OverlayOutput? overlays,
}) {
  final init = _Entry(code, target, raw);
  // An interpreter performs relocation before a caller's own entry. The
  // kernel can enter it directly if the image needs no initialization.
  final start = init.direct ? target : init.start;
  final image = init.direct
      ? code
      : code
            .including([
              Fragment.assembled(start, init.assemble(machine)),
            ], imports: init.hosted ? const [_libcStart] : const [])
            .forEntry(start);
  final result = _ElfImage(
    image,
    machine,
    .glibc,
    entry: start,
    initialization: init.direct || init.hosted ? null : init,
    namesFunctions: namesFunctions,
  );
  overlays?.call(image, image.linkedOverlays(result.addresses));
  return result.build();
}

const _libcStart = '__libc_start_main';

void _keepArmStack(Arm64Assembler a) => a
  ..address(1, linuxStack)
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
  if (keepsStack) a.store(sp, const Memory.relative(linuxStack));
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
