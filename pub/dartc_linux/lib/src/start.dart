part of '../dartc_linux.dart';

/// glibc's PTHREAD_MUTEX_INITIALIZER is all zero.
Uint8List linuxMutex(ElfMachine machine) =>
    Uint8List(machine == .arm64 ? 48 : 40);

/// glibc's PTHREAD_RECURSIVE_MUTEX_INITIALIZER_NP. Both ABIs put the
/// mutex kind at byte 16.
Uint8List linuxRecursiveMutex(ElfMachine machine) =>
    Uint8List(machine == .arm64 ? 48 : 40)..[16] = 1;

/// Both entries pass the kernel's argc and argv to [main]. Only a hosted
/// command takes a finalizer from the dynamic loader.
ByteImage linkLinuxCommand(
  NativeObject code,
  ElfMachine machine, {
  required String main,
  required bool namesFunctions,
}) {
  const start = '.linuxEntry';
  if (code.externals.isEmpty) {
    final count = code.readOnly.pointers.length + code.data.pointers.length;
    final seal = code.readOnly.bytes.isNotEmpty;
    final entry = switch (machine) {
      .arm64 => _armEntry(main, count, seal, code.finalizer),
      .x64 => _x64Entry(main, count, seal, code.finalizer),
    };
    return linkElf(
      code.including([Fragment.assembled(start, entry)]),
      machine,
      entry: start,
      namesFunctions: namesFunctions,
    );
  }
  final text = switch (machine) {
    .arm64 => _armStart(main),
    .x64 => _x64Start(main),
  };
  return linkElf(
    code.including(
      [Fragment.assembled(start, text)],
      imports: const [_libcStart],
    ),
    machine,
    entry: start,
    namesFunctions: namesFunctions,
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
