part of '../dartc_linux.dart';

/// Whether the processor has AVX: zero until a long copy or fill asks, and
/// then one or two. Threads that ask together store the same answer.
const linuxVectors = 'linux.vectors';

/// The last freed block of memory of C for each power of two up to 32 MiB.
const linuxFreed = 'linux.freed';

/// The zeroed storage that [code] needs besides what its image defines.
Map<String, int> linuxStorage(Iterable<Relocation> code) => {
  if (code.any((r) => r.symbol == linuxVectors)) linuxVectors: 4,
  if (code.any((r) => r.symbol == linuxFreed)) linuxFreed: 26 * 8,
};

/// Workers and the serial overlap path call the same private routine. An
/// embedding host is free to use its own memmove for its other calls.
Fragment linuxByteTransfer(ElfMachine machine, String symbol) =>
    Fragment.assembled(symbol, _bytes(machine, fill: false, overlap: true));

/// Copies or fills any number of bytes and returns the destination.
///
/// The first and last 16 bytes are read before anything is written and
/// written after everything else. Between them the destination is aligned,
/// so that no store crosses a line, and every group is read completely
/// before it is written. A copy that ascends then never overwrites a byte
/// it has yet to read, unless the destination starts inside the source.
/// With [overlap], unsigned subtraction finds that case, which descends.
/// Fewer than 16 bytes take two reads that meet or overlap, or three for
/// the first, middle and last of at most three bytes.
TextSection _bytes(
  ElfMachine machine, {
  required bool fill,
  bool overlap = false,
}) => machine == .arm64 ? _armBytes(fill, overlap) : _x64Bytes(fill, overlap);

TextSection _armBytes(bool fill, bool overlap) {
  final a = Arm64Assembler();
  final small = a.label(), descend = a.label(), ends = a.label();
  final last = fill ? 0 : 1;
  if (fill) a.neon(.dup16b, 0, 1);
  a
    ..cmpImmediate(2, 16)
    ..jumpIf(.lo, small)
    ..add(5, 0, 2);
  if (!fill) {
    a
      ..add(4, 1, 2)
      ..vector(0, 1, 0, load: true)
      ..vector(last, 4, -16, load: true)
      ..sub(4, 1, 0);
  }
  if (overlap) {
    a
      ..sub(6, 0, 1)
      ..cmp(6, 2)
      ..jumpIf(.lo, descend);
  }
  _armGroups(a, ends, fill: fill, down: false);
  a
    ..bind(ends)
    ..vector(0, 0, 0, load: false)
    ..vector(last, 5, -16, load: false)
    ..ret();
  if (overlap) {
    a.bind(descend);
    _armGroups(a, ends, fill: fill, down: true);
    a.jump(ends);
  }
  a.bind(small);
  if (fill) a.floatToBits(3, 0);
  _armSmall(a, fill);
  return a.finish().text;
}

/// x3 is the aligned position in the destination and x1 the one in the
/// source, x4 bytes away. x0 and x5 are the ends of the destination.
void _armGroups(
  Arm64Assembler a,
  CodeLabel ends, {
  required bool fill,
  required bool down,
}) {
  final group = a.label(), rest = a.label(), one = a.label();
  final more = down ? Condition.hi : Condition.lo;
  final edge = down ? 0 : 5, sign = down ? -1 : 1;
  void step(int bytes, void Function() transfer) {
    void move() {
      a.addSigned(3, 3, sign * bytes);
      if (!fill) a.addSigned(1, 1, sign * bytes);
    }

    if (down) move();
    transfer();
    if (!down) move();
    a
      ..cmp(3, 6)
      ..jumpIf(more, bytes == 16 ? one : group);
  }

  a
    ..addSigned(3, down ? 5 : 0, down ? -1 : 16)
    ..andImmediate(3, 3, -16);
  if (!fill) a.add(1, 3, 4);
  a
    ..addSigned(6, edge, -sign * 64)
    ..cmp(3, 6)
    ..jumpIf(more, rest, holds: false)
    ..bind(group);
  step(64, () {
    if (!fill) {
      a
        ..vectorPair(2, 3, 1, 0, load: true)
        ..vectorPair(4, 5, 1, 32, load: true);
    }
    a
      ..vectorPair(fill ? 0 : 2, fill ? 0 : 3, 3, 0, load: false)
      ..vectorPair(fill ? 0 : 4, fill ? 0 : 5, 3, 32, load: false);
  });
  a
    ..bind(rest)
    ..addSigned(6, edge, -sign * 16)
    ..cmp(3, 6)
    ..jumpIf(more, ends, holds: false)
    ..bind(one);
  step(16, () {
    if (!fill) a.vector(2, 1, 0, load: true);
    a.vector(fill ? 0 : 2, 3, 0, load: false);
  });
}

void _armSmall(Arm64Assembler a, bool fill) {
  final done = a.label();
  void transfer(Access width, List<int> offsets) {
    if (!fill) {
      a.loadWidth(width, 3, 1, 0);
      for (final (i, at) in offsets.indexed) {
        a.loadWidthAt(width, 4 + i, 1, at, isScaled: false);
      }
    }
    a.storeWidth(width, 3, 0, 0, scratch: 3);
    for (final (i, at) in offsets.indexed) {
      a.storeWidthAt(width, fill ? 3 : 4 + i, 0, at);
    }
    a.ret();
  }

  for (final width in [Access.i64, Access.u32]) {
    final less = a.label();
    a
      ..cmpImmediate(2, width.bytes)
      ..jumpIf(.lo, less)
      ..addSigned(6, 2, -width.bytes);
    transfer(width, [6]);
    a.bind(less);
  }
  a
    ..jumpIfZero(2, done)
    ..addSigned(6, 2, -1)
    ..lsrImmediate(7, 2, 1);
  transfer(.u8, [6, 7]);
  a
    ..bind(done)
    ..ret();
}

TextSection _x64Bytes(bool fill, bool overlap) {
  const ax = X64Assembler.rax, cx = X64Assembler.rcx, dx = X64Assembler.rdx;
  const di = X64Assembler.rdi, si = X64Assembler.rsi, r8 = X64Assembler.r8;
  const end = X64Assembler.r9;
  final a = X64Assembler();
  final small = a.label(), descend = a.label(), ends = a.label();
  final detect = a.label();
  final last = fill ? 0 : 1;
  a.mov(ax, di);
  if (fill) {
    a
      ..extendByte(si, si)
      ..constant(r8, 0x0101010101010101)
      ..imul(r8, si);
  }
  a
    ..binaryImmediate(.cmp, dx, 16)
    ..jumpIf(.below, small)
    ..lea(end, const Memory(di, index: dx));
  if (fill) {
    a
      ..bitsToFloat(0, r8)
      ..sse(.punpcklqdq, 0, 0);
  } else {
    a
      ..loadVector(0, const Memory(si))
      ..loadVector(last, const Memory(si, index: dx, offset: -16))
      ..binary(.sub, si, di);
  }
  if (overlap) {
    a
      ..mov(cx, si)
      ..neg(cx)
      ..binary(.cmp, cx, dx)
      ..jumpIf(.below, descend);
  }
  final wide = _x64Groups(a, ends, detect, fill: fill, down: false);
  a
    ..bind(ends)
    ..storeVector(0, const Memory(ax))
    ..storeVector(last, const Memory(end, offset: -16))
    ..ret();
  if (overlap) {
    a.bind(descend);
    final wide = _x64Groups(a, ends, detect, fill: fill, down: true);
    a.jump(ends);
    wide();
  }
  a.bind(small);
  _x64Small(a, fill);
  wide();
  a.bind(detect);
  _x64Detect(a);
  return a.finish().text;
}

/// RDI is the aligned position in the destination, and RSI the distance
/// from there to the source. RAX and R9 are the ends of the destination.
/// The result emits the wide groups, which the caller puts out of the way.
void Function() _x64Groups(
  X64Assembler a,
  CodeLabel ends,
  CodeLabel detect, {
  required bool fill,
  required bool down,
}) {
  const di = X64Assembler.rdi, si = X64Assembler.rsi, limit = X64Assembler.rcx;
  final group = a.label(), rest = a.label(), one = a.label();
  final again = a.label(), long = a.label();
  final more = down ? X64Condition.above : X64Condition.below;
  final edge = down ? X64Assembler.rax : X64Assembler.r9;
  final sign = down ? -1 : 1;
  void step(int bytes) {
    if (down) a.binaryImmediate(.sub, di, bytes);
    if (!fill) {
      for (var at = 0; at < bytes; at += 16) {
        a.loadVector(2 + at ~/ 16, Memory(di, index: si, offset: at));
      }
    }
    for (var at = 0; at < bytes; at += 16) {
      a.storeVector(fill ? 0 : 2 + at ~/ 16, Memory(di, offset: at));
    }
    if (!down) a.binaryImmediate(.add, di, bytes);
    a
      ..binary(.cmp, di, limit)
      ..jumpIf(more, bytes == 16 ? one : group);
  }

  a
    ..lea(di, Memory(down ? X64Assembler.r9 : di, offset: down ? -1 : 16))
    ..binaryImmediate(.and, di, -16)
    ..bind(again)
    ..lea(limit, Memory(edge, offset: -sign * 64))
    ..binary(.cmp, di, limit)
    ..jumpIf(more, rest, holds: false)
    ..lea(X64Assembler.r8, Memory(edge, offset: -sign * 256))
    ..binary(.cmp, di, X64Assembler.r8)
    ..jumpIf(more, long)
    ..bind(group);
  step(64);
  a
    ..bind(rest)
    ..lea(limit, Memory(edge, offset: -sign * 16))
    ..binary(.cmp, di, limit)
    ..jumpIf(more, ends, holds: false)
    ..bind(one);
  step(16);
  return () {
    a.bind(long);
    _x64Wide(a, group, detect, edge, fill: fill, down: down);
    a.jump(again);
  };
}

/// Moves groups of 128 bytes while at least one remains, or goes to
/// [narrow] on a processor without AVX. A second alignment step keeps every
/// store of 32 bytes within a line.
void _x64Wide(
  X64Assembler a,
  CodeLabel narrow,
  CodeLabel detect,
  int edge, {
  required bool fill,
  required bool down,
}) {
  const di = X64Assembler.rdi, si = X64Assembler.rsi, limit = X64Assembler.rcx;
  const state = X64Assembler.r8;
  final known = a.label(), even = a.label(), group = a.label();
  final sign = down ? -1 : 1;
  a
    ..loadWidth(.u32, state, const Memory.relative(linuxVectors))
    ..test(state, state)
    ..jumpIf(.notEqual, known)
    ..callLabel(detect)
    ..bind(known)
    ..binaryImmediate(.cmp, state, 1)
    ..jumpIf(.equal, narrow)
    ..testByteImmediate(di, 16)
    ..jumpIf(.equal, even);
  if (down) a.binaryImmediate(.sub, di, 16);
  if (!fill) a.loadVector(2, const Memory(di, index: si));
  a.storeVector(fill ? 0 : 2, const Memory(di));
  if (!down) a.binaryImmediate(.add, di, 16);
  a.bind(even);
  if (fill) a.repeatLow();
  a
    ..lea(limit, Memory(edge, offset: -sign * 128))
    ..bind(group);
  if (down) a.binaryImmediate(.sub, di, 128);
  for (var i = 0; !fill && i < 4; i++) {
    a.loadWide(2 + i, Memory(di, index: si, offset: 32 * i));
  }
  for (var i = 0; i < 4; i++) {
    a.storeWide(fill ? 0 : 2 + i, Memory(di, offset: 32 * i));
  }
  if (!down) a.binaryImmediate(.add, di, 128);
  a
    ..binary(.cmp, di, limit)
    ..jumpIf(down ? .above : .below, group)
    ..endWide();
}

/// Leaves the answer in R8 and keeps every other register but RDX, which
/// held the length that the ends of the destination replaced.
void _x64Detect(X64Assembler a) {
  const kept = [X64Assembler.rax, X64Assembler.rbx, X64Assembler.rcx];
  const state = X64Assembler.r8;
  final no = a.label();
  kept.forEach(a.push);
  a
    ..constant(state, 1)
    ..canUseWide(no: no)
    ..constant(state, 2)
    ..bind(no)
    ..storeWidth(.u32, state, const Memory.relative(linuxVectors), scratch: 0);
  kept.reversed.forEach(a.pop);
  a.ret();
}

void _x64Small(X64Assembler a, bool fill) {
  const cx = X64Assembler.rcx, dx = X64Assembler.rdx;
  const di = X64Assembler.rdi, si = X64Assembler.rsi;
  const values = [X64Assembler.r8, X64Assembler.r9, X64Assembler.r10];
  final done = a.label();
  void transfer(Access width, List<Memory Function(int)> places) {
    if (!fill) {
      for (final (i, at) in places.indexed) {
        a.loadWidth(width, values[i], at(si));
      }
    }
    for (final (i, at) in places.indexed) {
      a.storeWidth(width, values[fill ? 0 : i], at(di), scratch: 0);
    }
    a.ret();
  }

  Memory last(int base, int width) => Memory(base, index: dx, offset: -width);
  for (final width in [Access.i64, Access.u32]) {
    final less = a.label();
    a
      ..binaryImmediate(.cmp, dx, width.bytes)
      ..jumpIf(.below, less);
    transfer(width, [Memory.new, (base) => last(base, width.bytes)]);
    a.bind(less);
  }
  a
    ..test(dx, dx)
    ..jumpIf(.equal, done)
    ..mov(cx, dx)
    ..shiftImmediate(.shr, cx, 1);
  transfer(.u8, [
    Memory.new,
    (base) => Memory(base, index: cx),
    (base) => last(base, 1),
  ]);
  a
    ..bind(done)
    ..ret();
}
