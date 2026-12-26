part of '../dartc_x86_64.dart';

/// Whether the processor has the instructions for ciphers: zero until a
/// function asks, and then one or two. Threads that ask together store the same
/// answer.
const cipherState = 'dartc.ciphers';

/// Answers [cipherInstructions] by the feature bits of the processor for AES,
/// PCLMULQDQ and SSSE3, which has PSHUFB.
Fragment cipherProbe(String symbol) {
  const ax = X64Assembler.rax, cx = X64Assembler.rcx, bx = X64Assembler.rbx;
  const needed = 1 << 25 | 1 << 1 | 1 << 9;
  final a = X64Assembler(), known = CodeLabel(), end = CodeLabel();
  a
    ..loadWidth(.word32, ax, const .relative(cipherState))
    ..test(ax, ax)
    ..jumpIf(.notEqual, known)
    ..push(bx)
    ..constant(ax, 1)
    .._identify()
    ..pop(bx)
    ..constant(ax, 1)
    ..binaryImmediate(.and, cx, needed)
    ..binaryImmediate(.cmp, cx, needed)
    ..jumpIf(.notEqual, end)
    ..constant(ax, 2)
    ..bind(end)
    ..storeWidth(.word32, ax, const .relative(cipherState))
    ..bind(known)
    ..binaryImmediate(.sub, ax, 1)
    ..ret();
  return Fragment.assembled(symbol, a.finish().text);
}
