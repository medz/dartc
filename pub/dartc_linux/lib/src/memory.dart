part of '../dartc_linux.dart';

/// Whether the processor has AVX: zero until a long copy or fill asks, and
/// then one or two. Threads that ask together store the same answer.
const linuxVectors = 'linux.vectors';

/// The lock, the freed blocks and the balance of the memory of C for each
/// power of two up to 32 MiB.
const _linuxSizes = 'linux.sizes';

/// The initial stack of a command, which its entry stores for code that names
/// it, and the address of the function that reads clocks once it is known.
const _linuxStack = 'linux.stack', _linuxClock = 'linux.clock';

/// The zeroed storage that [code] needs besides what its image defines.
Map<String, int> linuxStorage(Iterable<Relocation> code) => {
  for (final (symbol, bytes) in const [
    (linuxVectors, 4),
    (_linuxSizes, 26 * 24),
    (_linuxStack, 8),
    (_linuxClock, 8),
  ])
    if (code.any((r) => r.symbol == symbol)) symbol: bytes,
};

/// Workers and the serial overlap path call the same private routine. An
/// embedding host is free to use its own memmove for its other calls.
Fragment linuxByteTransfer(ElfMachine machine, String symbol) =>
    Fragment.assembled(symbol, _bytes(machine, fill: false));

/// Copies or fills up to 64 bytes on ARM64, and goes to [longer] for more. A
/// program that has that from another image takes longer to get there.
Fragment fewBytes(String symbol, String longer, {required bool fill}) =>
    Fragment.assembled(symbol, _armBytes(fill, longer: longer));

/// Copies or fills any number of bytes and returns the destination.
///
/// Up to 96 bytes are read completely before anything is written, by reads
/// from both ends that meet or overlap. A longer transfer keeps what those
/// read, 32 bytes where it starts and 64 where it ends, and writes them at
/// last. Between them it moves groups of 64 bytes, on x64 to an aligned
/// destination, so that no store crosses a line, and on ARM64 from an aligned
/// source. It reads every group before it writes
/// it. A copy that ascends then never overwrites a byte it has yet to read,
/// unless the destination starts inside the source. Unsigned subtraction finds
/// that case, which descends.
TextSection _bytes(ElfMachine machine, {required bool fill}) =>
    machine == .arm64 ? _armBytes(fill) : _x64Bytes(fill);

TextSection _armBytes(bool fill, {String? longer}) {
  final a = Arm64Assembler();
  final small = CodeLabel(), more = CodeLabel();
  final both = CodeLabel(), long = CodeLabel();
  void finish() => a
    ..vector(0, 0, 0, load: false)
    ..vector(fill ? 0 : 1, 5, -16, load: false)
    ..ret();
  if (fill) a.repeatByte(0, 1);
  a
    ..cmpImmediate(2, 16)
    ..jumpIf(.lo, small)
    ..add(5, 0, 2);
  if (!fill) {
    a
      ..add(4, 1, 2)
      ..vector(0, 1, 0, load: true)
      ..vector(1, 4, -16, load: true);
  }
  a
    ..cmpImmediate(2, 32)
    ..jumpIf(.hi, more);
  finish();
  a.bind(more);
  if (!fill) {
    a
      ..vector(2, 1, 16, load: true)
      ..vector(3, 4, -32, load: true);
  }
  a
    ..cmpImmediate(2, 64)
    ..jumpIf(.hi, long)
    ..bind(both)
    ..vector(fill ? 0 : 2, 0, 16, load: false)
    ..vector(fill ? 0 : 3, 5, -32, load: false);
  finish();
  a.bind(long);
  if (longer != null) {
    a.tailCall(longer);
  } else {
    _armLong(a, both, fill: fill);
  }
  a.bind(small);
  if (fill) a.floatToBits(3, 0);
  _armSmall(a, fill);
  return a.finish().text;
}

/// The rest of [_armBytes] for more than 64 bytes, up to what [both] writes.
void _armLong(Arm64Assembler a, CodeLabel both, {required bool fill}) {
  final descend = CodeLabel(), rest = CodeLabel();
  if (!fill) a.vectorPair(6, 7, 4, -64, load: true);
  a
    ..cmpImmediate(2, 96)
    ..jumpIf(.ls, rest);
  if (!fill) {
    a
      ..sub(6, 0, 1)
      ..cmp(6, 2)
      ..jumpIf(.lo, descend);
  }
  if (fill) _armZeros(a, rest);
  _armGroups(a, fill: fill, down: false);
  a
    ..bind(rest)
    ..vectorPair(fill ? 0 : 6, fill ? 0 : 7, 5, -64, load: false)
    ..jump(both);
  if (!fill) {
    a
      ..bind(descend)
      ..vectorPair(6, 7, 1, 32, load: true);
    _armGroups(a, fill: fill, down: true);
    a
      ..vectorPair(6, 7, 0, 32, load: false)
      ..jump(both);
  }
}

/// Clears lines of the cache without a store for each part, then goes to
/// [rest]. Only zero and a long fill take this way, on a processor where such
/// a line has 64 bytes.
void _armZeros(Arm64Assembler a, CodeLabel rest) {
  final others = CodeLabel(), line = CodeLabel();
  a
    ..cmpImmediate(2, 256)
    ..jumpIf(.lo, others)
    ..floatToBits(3, 0)
    ..jumpIfZero(3, others, isZero: false)
    ..readZeroLine(3)
    ..cmpImmediate(3, 4)
    ..jumpIf(.ne, others)
    ..vectorPair(0, 0, 0, 32, load: false)
    ..addSigned(3, 0, 64)
    ..andImmediate(3, 3, -64)
    ..addSigned(6, 5, -64)
    ..bind(line)
    ..zeroLine(3)
    ..addSigned(3, 3, 64)
    ..cmp(3, 6)
    ..jumpIf(.lo, line)
    ..jump(rest)
    ..bind(others);
}

/// Moves more than 96 bytes but for the 32 where it starts and the last 64 or
/// less. x3 is the position in the destination and x1 the one in the source,
/// x4 bytes away. That one is aligned, as a load across two lines costs more
/// than a store. x0 and x5 are the ends of the destination.
void _armGroups(Arm64Assembler a, {required bool fill, required bool down}) {
  final group = CodeLabel();
  final more = down ? Condition.hi : Condition.lo;
  final edge = down ? 0 : 5, sign = down ? -1 : 1;
  void move() {
    a.addSigned(3, 3, sign * 64);
    if (!fill) a.addSigned(1, 1, sign * 64);
  }

  if (!fill) a.sub(4, 1, 0);
  a.addSigned(3, down ? 5 : 0, down ? -17 : 32);
  if (fill) {
    a.andImmediate(3, 3, -16);
  } else {
    a
      ..add(1, 3, 4)
      ..andImmediate(1, 1, -16)
      ..sub(3, 1, 4);
  }
  a
    ..addSigned(6, edge, -sign * 64)
    ..bind(group);
  if (down) move();
  if (!fill) {
    a
      ..vectorPair(16, 17, 1, 0, load: true)
      ..vectorPair(18, 19, 1, 32, load: true);
  }
  a
    ..vectorPair(fill ? 0 : 16, fill ? 0 : 17, 3, 0, load: false)
    ..vectorPair(fill ? 0 : 18, fill ? 0 : 19, 3, 32, load: false);
  if (!down) move();
  a
    ..cmp(3, 6)
    ..jumpIf(more, group);
}

void _armSmall(Arm64Assembler a, bool fill) {
  final done = CodeLabel();
  void transfer(AccessWidth width, List<int> offsets) {
    if (!fill) {
      a.loadWidth(width, 3, 1, 0);
      for (final (i, at) in offsets.indexed) {
        a.loadWidthAt(width, 4 + i, 1, at);
      }
    }
    a.storeWidth(width, 3, 0, 0);
    for (final (i, at) in offsets.indexed) {
      a.storeWidthAt(width, fill ? 3 : 4 + i, 0, at);
    }
    a.ret();
  }

  for (final width in [AccessWidth.word, AccessWidth.word32]) {
    final less = CodeLabel();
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
  transfer(.byte, [6, 7]);
  a
    ..bind(done)
    ..ret();
}

TextSection _x64Bytes(bool fill) {
  const ax = X64Assembler.rax, cx = X64Assembler.rcx, dx = X64Assembler.rdx;
  const di = X64Assembler.rdi, si = X64Assembler.rsi, r8 = X64Assembler.r8;
  const end = X64Assembler.r9;
  final a = X64Assembler();
  final small = CodeLabel(), more = CodeLabel(), detect = CodeLabel();
  final both = CodeLabel(), long = CodeLabel(), rest = CodeLabel();
  final descend = CodeLabel();
  void finish() => a
    ..storeVector(0, const Memory(ax))
    ..storeVector(fill ? 0 : 1, const Memory(end, offset: -16))
    ..ret();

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
    a.bitsToFloat(0, r8);
    a.sse(.punpcklqdq, 0, 0);
  } else {
    a.loadVector(0, const Memory(si));
    a.loadVector(1, const Memory(si, index: dx, offset: -16));
  }
  a
    ..binaryImmediate(.cmp, dx, 32)
    ..jumpIf(.above, more);
  finish();
  a.bind(more);
  if (!fill) {
    a
      ..loadVector(6, const Memory(si, offset: 16))
      ..loadVector(7, const Memory(si, index: dx, offset: -32));
  }
  a
    ..binaryImmediate(.cmp, dx, 64)
    ..jumpIf(.above, long)
    ..bind(both)
    ..storeVector(fill ? 0 : 6, const Memory(ax, offset: 16))
    ..storeVector(fill ? 0 : 7, const Memory(end, offset: -32));
  finish();
  a.bind(long);
  if (!fill) _x64Next(a, const Memory(si, index: dx, offset: -64));
  a
    ..binaryImmediate(.cmp, dx, 96)
    ..jumpIf(.belowOrEqual, rest);
  if (!fill) {
    a
      ..mov(cx, di)
      ..binary(.sub, cx, si)
      ..binary(.cmp, cx, dx)
      ..jumpIf(.below, descend);
  }
  final wide = _x64Groups(a, detect, fill: fill, down: false);
  a.bind(rest);
  _x64Next(a, const Memory(end, offset: -64), value: fill ? 0 : 8);
  a.jump(both);
  if (!fill) {
    a.bind(descend);
    _x64Next(a, const Memory(si, offset: 32));
    final wide = _x64Groups(a, detect, fill: fill, down: true);
    _x64Next(a, const Memory(ax, offset: 32), value: 8);
    a.jump(both);
    wide();
  }
  a.bind(small);
  _x64Small(a, fill);
  wide();
  a.bind(detect);
  _x64Detect(a);
  return a.finish().text;
}

/// Reads the 32 bytes at [place], or writes those of [value] on. One value
/// fills both halves.
void _x64Next(X64Assembler a, Memory place, {int? value}) {
  for (final i in [0, 1]) {
    final half = Memory(
      place.base,
      index: place.index,
      offset: place.offset + 16 * i,
    );
    if (value == null) {
      a.loadVector(8 + i, half);
    } else {
      a.storeVector(value == 0 ? 0 : value + i, half);
    }
  }
}

/// Moves more than 96 bytes but for the 32 where it starts and the last 64 or
/// less. RDI is the aligned position in the destination, and RSI the distance
/// from there to the source. RAX and R9 are the ends of the destination. The
/// result emits the wide groups, which the caller puts out of the way.
void Function() _x64Groups(
  X64Assembler a,
  CodeLabel detect, {
  required bool fill,
  required bool down,
}) {
  const di = X64Assembler.rdi, si = X64Assembler.rsi, limit = X64Assembler.rcx;
  final group = CodeLabel(), rest = CodeLabel();
  final again = CodeLabel(), long = CodeLabel();
  final more = down ? X64Condition.above : X64Condition.below;
  final edge = down ? X64Assembler.rax : X64Assembler.r9;
  final sign = down ? -1 : 1;
  if (!fill) a.binary(.sub, si, di);
  a
    ..lea(di, Memory(down ? X64Assembler.r9 : di, offset: down ? -17 : 32))
    ..binaryImmediate(.and, di, -16)
    ..bind(again)
    ..lea(limit, Memory(edge, offset: -sign * 64))
    ..binary(.cmp, di, limit)
    ..jumpIf(more, rest, holds: false)
    ..lea(X64Assembler.r8, Memory(edge, offset: -sign * 256))
    ..binary(.cmp, di, X64Assembler.r8)
    ..jumpIf(more, long)
    ..bind(group);
  if (down) a.binaryImmediate(.sub, di, 64);
  for (var at = 0; !fill && at < 64; at += 16) {
    a.loadVector(2 + at ~/ 16, Memory(di, index: si, offset: at));
  }
  for (var at = 0; at < 64; at += 16) {
    a.storeVector(fill ? 0 : 2 + at ~/ 16, Memory(di, offset: at));
  }
  if (!down) a.binaryImmediate(.add, di, 64);
  a
    ..binary(.cmp, di, limit)
    ..jumpIf(more, group)
    ..bind(rest);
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
  final known = CodeLabel(), even = CodeLabel(), group = CodeLabel();
  final sign = down ? -1 : 1;
  a
    ..loadWidth(.word32, state, const Memory.relative(linuxVectors))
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
  final no = CodeLabel();
  kept.forEach(a.push);
  a
    ..constant(state, 1)
    ..canUseWide(no: no)
    ..constant(state, 2)
    ..bind(no)
    ..storeWidth(.word32, state, const Memory.relative(linuxVectors));
  kept.reversed.forEach(a.pop);
  a.ret();
}

void _x64Small(X64Assembler a, bool fill) {
  const cx = X64Assembler.rcx, dx = X64Assembler.rdx;
  const di = X64Assembler.rdi, si = X64Assembler.rsi;
  const values = [X64Assembler.r8, X64Assembler.r9, X64Assembler.r10];
  final done = CodeLabel();
  void transfer(AccessWidth width, List<Memory Function(int)> places) {
    if (!fill) {
      for (final (i, at) in places.indexed) {
        a.loadWidth(width, values[i], at(si));
      }
    }
    for (final (i, at) in places.indexed) {
      a.storeWidth(width, values[fill ? 0 : i], at(di));
    }
    a.ret();
  }

  Memory last(int base, int width) => Memory(base, index: dx, offset: -width);
  for (final width in [AccessWidth.word, AccessWidth.word32]) {
    final less = CodeLabel();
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
  transfer(.byte, [
    Memory.new,
    (base) => Memory(base, index: cx),
    (base) => last(base, 1),
  ]);
  a
    ..bind(done)
    ..ret();
}
