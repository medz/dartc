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
/// command takes a finalizer from the dynamic loader. If an ARM64 command
/// names a zero-initialized [capabilities] word, save AT_HWCAP there before
/// user code or a native constructor can replace the environment.
ByteImage linkLinuxCommand(
  NativeObject code,
  ElfMachine machine, {
  required String main,
  required bool namesFunctions,
  String? capabilities,
}) => _executable(
  code,
  machine,
  main,
  namesFunctions,
  raw: false,
  capabilities: capabilities,
);

ByteImage _executable(
  NativeObject code,
  ElfMachine machine,
  String target,
  bool namesFunctions, {
  required bool raw,
  String? capabilities,
}) {
  final init = _Entry(code, target, raw, capabilities);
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
  return _ElfImage(
    image,
    machine,
    entry: start,
    initialization: init.direct || init.hosted ? null : init,
    namesFunctions: namesFunctions,
  ).build();
}

const _libcStart = '__libc_start_main';

// The kernel supplies argv[argc] == NULL, a null-terminated environment
// and finally tag/value pairs ending at AT_NULL. Keep argc, argv and the
// loader's finalizer intact. A missing tag leaves the baseline ISA selected.
void _armCapabilities(Arm64Assembler a, String? word, int argc, int argv) {
  if (word == null) return;
  final env = a.label(), aux = a.label(), done = a.label();
  a
    ..addScaled(9, argv, argc, 3)
    ..bind(env)
    ..load(10, 9, 8)
    ..addSigned(9, 9, 8)
    ..jumpIfZero(10, env, isZero: false)
    ..bind(aux)
    ..load(10, 9, 8)
    ..jumpIfZero(10, done)
    ..addSigned(9, 9, 16)
    ..addSigned(10, 10, -16) // AT_HWCAP
    ..jumpIfZero(10, aux, isZero: false)
    ..load(10, 9, 0)
    ..address(9, word)
    ..store(10, 9, 0)
    ..bind(done);
}

TextSection _armStart(String main, String? capabilities) {
  const sp = Arm64Assembler.stack;
  final a = Arm64Assembler()
    ..constant(Arm64Assembler.frame, 0)
    ..constant(30, 0)
    ..mov(5, 0)
    ..load(1, sp, 0)
    ..addSigned(2, sp, 8);
  _armCapabilities(a, capabilities, 1, 2);
  a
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
