part of '../dartc_x86_64.dart';

/// The symbol of [processorFeatures].
const featuresSymbol = 'dartc:machine.processorFeatures';

Fragment features() {
  final a = X64Assembler()
    ..push(X64Assembler.rbx)
    ..constant(X64Assembler.rax, 1)
    .._identify()
    ..pop(X64Assembler.rbx)
    ..mov(X64Assembler.rax, X64Assembler.rcx)
    ..ret();
  return Fragment.assembled(featuresSymbol, a.finish().text);
}

/// AVX instructions on 32 bytes in the first eight registers. Only a
/// processor and a kernel that [canUseWide] accepts can run them.
extension WideVectors on X64Assembler {
  void _wide(int opcode, int register, Memory at) {
    if (register > 7 || at.base > 7 || (at.index ?? 0) > 7) {
      throw ArgumentError('A two-byte VEX prefix has no high registers.');
    }
    // No second source, 256 bits, no mandatory prefix.
    _byte(0xc5);
    _byte(0xfc);
    _memory(opcode, register, at, wide: false);
  }

  void loadWide(int d, Memory at) => _wide(0x10, d, at);
  void storeWide(int s, Memory at) => _wide(0x11, s, at);

  /// VINSERTF128 copies the low half of YMM0 into its high half.
  void repeatLow() => const [0xc4, 0xe3, 0x7d, 0x18, 0xc0, 1].forEach(_byte);

  /// VZEROUPPER keeps the low halves and ends the penalty for SSE.
  void endWide() => const [0xc5, 0xf8, 0x77].forEach(_byte);

  /// CPUID asks for what RAX says and overwrites RAX, RBX, RCX and RDX.
  void _identify() => const [0x0f, 0xa2].forEach(_byte);

  /// Goes to [no] unless the processor has AVX, and with [fused] also FMA, and
  /// the kernel saves the registers. Overwrites RAX, RBX, RCX and RDX.
  void canUseWide({required CodeLabel no, bool fused = false}) {
    const ax = X64Assembler.rax, cx = X64Assembler.rcx;
    const avx = 1 << 28 | 1 << 27; // AVX and OSXSAVE
    void requires(int register, int bits) {
      binaryImmediate(.and, register, bits);
      binaryImmediate(.cmp, register, bits);
      jumpIf(.notEqual, no);
    }

    constant(ax, 1);
    _identify();
    requires(cx, fused ? avx | 1 << 12 : avx);
    constant(cx, 0);
    const [0x0f, 0x01, 0xd0].forEach(_byte); // XGETBV
    requires(ax, 6);
  }
}
