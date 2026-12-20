part of '../dartc_linux.dart';

/// Workers and the serial overlap path call the same private routine. An
/// embedding host is free to use its own memmove for its other calls.
Fragment linuxByteTransfer(ElfMachine machine, String symbol) =>
    Fragment.assembled(symbol, _bytes(machine, fill: false, overlap: true));

TextSection _bytes(
  ElfMachine machine, {
  required bool fill,
  bool overlap = false,
}) {
  if (machine == .x64) return _x64Bytes(fill, overlap);
  // x0 is the result. x3 advances with the destination and x1 with the
  // source. Unsigned subtraction selects a backwards copy precisely when
  // the destination starts inside the source at a higher address.
  final a = Arm64Assembler();
  final forward = a.label(), done = a.label();
  a
    ..mov(3, 0)
    ..jumpIfZero(2, done);
  if (overlap) {
    a
      ..sub(4, 0, 1)
      ..jumpIfZero(4, done)
      ..cmp(4, 2)
      ..jumpIf(.hs, forward)
      ..add(3, 3, 2)
      ..add(1, 1, 2);
    _armBytes(a, fill: false, backward: true);
    a.bind(forward);
  }
  if (fill) {
    a
      ..andImmediate(4, 1, 255)
      ..constant(5, 0x0101010101010101)
      ..mul(4, 4, 5);
  }
  _armBytes(a, fill: fill, backward: false);
  a
    ..bind(done)
    ..ret();
  return a.finish().text;
}

void _armBytes(Arm64Assembler a, {required bool fill, required bool backward}) {
  final pairs = a.label(),
      tail = a.label(),
      bytes = a.label(),
      done = a.label();
  void advance(int step) {
    if (!fill) a.addSigned(1, 1, step);
    a.addSigned(3, 3, step);
  }

  // Load an entire group before writing any of it, even for a one-byte
  // shift. No access extends to a byte beyond the requested interval.
  a
    ..bind(pairs)
    ..cmpImmediate(2, 16)
    ..jumpIf(.lo, tail);
  if (backward) advance(-16);
  if (!fill) a.pair(4, 5, 1, 0, load: true, float: false);
  a.pair(4, fill ? 4 : 5, 3, 0, load: false, float: false);
  if (!backward) advance(16);
  a
    ..addSigned(2, 2, -16)
    ..jump(pairs)
    ..bind(tail)
    ..jumpIfZero(2, done)
    ..bind(bytes);
  if (backward) advance(-1);
  if (!fill) a.loadWidth(.u8, 4, 1, 0);
  a.storeWidth(.u8, 4, 3, 0, scratch: 6);
  if (!backward) advance(1);
  a
    ..addSigned(2, 2, -1)
    ..jumpIfZero(2, bytes, isZero: false)
    ..bind(done);
  if (backward) a.ret();
}

TextSection _x64Bytes(bool fill, bool overlap) {
  const ax = X64Assembler.rax, cx = X64Assembler.rcx;
  const di = X64Assembler.rdi, si = X64Assembler.rsi;
  final a = X64Assembler()
    ..mov(cx, X64Assembler.rdx)
    ..mov(fill ? X64Assembler.r8 : ax, di);
  if (overlap) {
    final forward = a.label(), done = a.label();
    a
      ..binary(.sub, di, si)
      ..jumpIf(.equal, done)
      ..binary(.cmp, di, cx)
      ..mov(di, ax)
      ..jumpIf(.aboveOrEqual, forward)
      ..binary(.add, di, cx)
      ..binary(.add, si, cx)
      ..binaryImmediate(.sub, di, 1)
      ..binaryImmediate(.sub, si, 1)
      ..repeatBytes(fill: false, backwards: true)
      ..bind(done)
      ..ret()
      ..bind(forward);
  }
  if (fill) a.mov(ax, si);
  a.repeatBytes(fill: fill);
  if (fill) a.mov(ax, X64Assembler.r8);
  a.ret();
  return a.finish().text;
}
