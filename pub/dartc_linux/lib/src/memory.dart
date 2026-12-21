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
  if (fill) return _armFill();
  // x0 is the result. x3 advances with the destination and x1 with the
  // source. Unsigned subtraction selects a backwards copy precisely when
  // the destination starts inside the source at a higher address.
  final a = Arm64Assembler();
  final forward = a.label(), done = a.label();
  a.mov(3, 0);
  if (overlap) {
    a
      ..sub(4, 0, 1)
      ..jumpIfZero(4, done)
      ..cmp(4, 2)
      ..jumpIf(.hs, forward)
      ..add(3, 3, 2)
      ..add(1, 1, 2);
    _armCopy(a, backward: true, align: true);
    a.bind(forward);
  }
  _armCopy(a, backward: false, align: overlap);
  a
    ..bind(done)
    ..ret();
  return a.finish().text;
}

/// This private fill can write the same bytes twice. Cover the first 16
/// bytes, then descend in whole vectors until the two ranges meet or
/// overlap. Both paths write the low byte of w1 and return the original x0.
TextSection _armFill() {
  final a = Arm64Assembler();
  final small = a.label(), groups = a.label(), bytes = a.label();
  final done = a.label();
  a
    ..cmpImmediate(2, 16)
    ..jumpIf(.lo, small)
    ..neon(.dup16b, 0, 1)
    ..storeVector(0, 0)
    ..addSigned(2, 2, -16)
    ..bind(groups)
    ..storeVector(0, 0, index: 2)
    ..subsImmediate(2, 2, 16)
    ..jumpIf(.hi, groups)
    ..bind(done)
    ..ret()
    ..bind(small)
    ..jumpIfZero(2, done)
    ..bind(bytes)
    ..addSigned(2, 2, -1)
    ..storeByteAt(1, 0, 2)
    ..jumpIfZero(2, bytes, isZero: false)
    ..ret();
  return a.finish().text;
}

void _armCopy(Arm64Assembler a, {required bool backward, required bool align}) {
  final start = a.label(), pairs = a.label(), tail = a.label();
  final bytes = a.label(), done = a.label();
  a.bind(start);
  if (align) {
    // A shifted view can put a store across a boundary in every group.
    // Peel from the end we are copying until the destination is aligned.
    a
      ..andImmediate(5, 3, 15)
      ..jumpIfZero(5, tail, isZero: false);
  }
  // A whole group is read before either word is written. Pre-decrement
  // from the exclusive end, or post-increment from the first byte.
  a
    ..bind(pairs)
    ..cmpImmediate(2, 16)
    ..jumpIf(.lo, tail)
    ..stepPair(4, 5, 1, load: true, backward: backward)
    ..stepPair(4, 5, 3, load: false, backward: backward)
    ..addSigned(2, 2, -16)
    ..jump(pairs)
    ..bind(tail)
    ..jumpIfZero(2, done)
    ..bind(bytes)
    ..stepByte(4, 1, load: true, backward: backward)
    ..stepByte(4, 3, load: false, backward: backward)
    ..addSigned(2, 2, -1);
  if (align) {
    a.jump(start);
  } else {
    a.jumpIfZero(2, bytes, isZero: false);
  }
  a.bind(done);
  if (backward) a.ret();
}

TextSection _x64Bytes(bool fill, bool overlap) {
  if (overlap) return _x64Move();
  const ax = X64Assembler.rax, cx = X64Assembler.rcx;
  const di = X64Assembler.rdi, si = X64Assembler.rsi;
  final a = X64Assembler()
    ..mov(cx, X64Assembler.rdx)
    ..mov(fill ? X64Assembler.r8 : ax, di);
  if (fill) a.mov(ax, si);
  a.repeatBytes(fill: fill);
  if (fill) a.mov(ax, X64Assembler.r8);
  a.ret();
  return a.finish().text;
}

/// Both directions load every source lane before the first store. A byte
/// more or less than a full group is a common case for shifted views.
TextSection _x64Move() {
  const ax = X64Assembler.rax, cx = X64Assembler.rcx, dx = X64Assembler.rdx;
  const di = X64Assembler.rdi, si = X64Assembler.rsi;
  const group = 64;
  final a = X64Assembler();
  final check = a.label(),
      copy = a.label(),
      forward = a.label(),
      done = a.label();
  a
    ..mov(ax, di)
    ..mov(cx, dx)
    ..mov(dx, di)
    ..binary(.sub, dx, si)
    ..jumpIf(.equal, done)
    ..binary(.cmp, dx, cx)
    ..constant(dx, group)
    ..jumpIf(.aboveOrEqual, check)
    ..neg(dx)
    ..lea(si, Memory(si, index: cx, offset: -group))
    ..lea(di, Memory(di, index: cx, offset: -group))
    ..jump(check)
    ..bind(copy);
  for (var lane = 0; lane < group ~/ 16; lane++) {
    a.loadVector(lane, Memory(si, offset: lane * 16));
  }
  for (var lane = 0; lane < group ~/ 16; lane++) {
    a.storeVector(lane, Memory(di, offset: lane * 16));
  }
  a
    ..binary(.add, si, dx)
    ..binary(.add, di, dx)
    ..bind(check)
    ..binaryImmediate(.sub, cx, group)
    ..jumpIf(.aboveOrEqual, copy)
    // Subtracting a complete group preserves the low six bits.
    ..binaryImmediate(.and, cx, group - 1)
    ..jumpIf(.equal, done)
    ..test(dx, dx)
    ..jumpIf(.greater, forward)
    // The next backwards group would end at the last remaining byte.
    ..binaryImmediate(.add, si, group - 1)
    ..binaryImmediate(.add, di, group - 1)
    ..repeatBytes(fill: false, backwards: true)
    ..bind(done)
    ..ret()
    ..bind(forward)
    ..repeatBytes(fill: false)
    ..ret();
  return a.finish().text;
}
