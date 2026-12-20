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
}) => _executable(code, machine, main, namesFunctions, raw: false);

ByteImage _executable(
  NativeObject code,
  ElfMachine machine,
  String target,
  bool namesFunctions, {
  required bool raw,
}) {
  ByteImage build(NativeObject image, String start) => _ElfImage(
    image,
    machine,
    entry: start,
    namesFunctions: namesFunctions,
  ).build();

  final hosted = code.externals.isNotEmpty;
  final count = code.readOnly.pointers.length + code.data.pointers.length;
  final seal = code.readOnly.bytes.isNotEmpty;
  final finalizer = code.finalizer;
  // An interpreter performs this work before a caller's own entry. The
  // kernel can also enter it directly if the image needs no initialization.
  if (raw && (hosted || (count == 0 && !seal && finalizer == null))) {
    return build(code, target);
  }
  final text = switch ((hosted, machine)) {
    (true, .arm64) => _armStart(target),
    (true, .x64) => _x64Start(target),
    (false, .arm64) => _armEntry(target, count, seal, finalizer, raw: raw),
    (false, .x64) => _x64Entry(target, count, seal, finalizer, raw: raw),
  };
  final start = raw ? '.linuxInit' : '.linuxEntry';
  return build(
    code
        .including([
          Fragment.assembled(start, text),
        ], imports: hosted ? const [_libcStart] : const [])
        .forEntry(start),
    start,
  );
}

const _libcStart = '__libc_start_main';

TextSection _armStart(String main) {
  const sp = Arm64Assembler.stack;
  final a = Arm64Assembler()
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

TextSection _x64Start(String main) {
  const sp = X64Assembler.rsp, fp = X64Assembler.rbp;
  const cx = X64Assembler.rcx, dx = X64Assembler.rdx, r8 = X64Assembler.r8;
  final a = X64Assembler()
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
