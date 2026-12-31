/// Writes AArch64 instructions one after another, for code without a function in
/// LIR.
library;

import 'package:dartc_ir/lir.dart' show AccessWidth;
import 'package:dartc_ir/ssa.dart'
    show
        CatchMark,
        caughtObject,
        compareExchange,
        enterC,
        noted,
        returnFromC,
        suspendedFrames,
        throwOutward,
        trampolineBytes,
        trampolineCount,
        trampolineDataBytes,
        trampolineDistance,
        trampolines,
        unwindEntries;
import 'package:dartc_isa/allocation.dart' show mayEndAt, restoreOrder;
import 'package:dartc_isa/dartc_isa.dart';
import 'package:dartc_object/dartc_object.dart';

import 'src/encoding.dart' as a64;

export 'src/encoding.dart' show Condition;

/// A64 instructions on physical registers. X and SIMD registers are each
/// numbered from zero. Memory displacements and code positions are in bytes.
final class Arm64Assembler() extends Assembler {
  static const frame = a64.frame, stack = a64.sp;
  final _words = CodeBuffer();
  final _branches = <(int, CodeLabel, int)>[];
  final _refs = <Relocation>[];

  @override
  int get offset => _words.length;

  @override
  Assembly finish([Map<String, int> symbols = const {}]) {
    for (final (pc, label, bits) in _branches) {
      final distance = (label.offset - pc) >> 2;
      if (distance.bitLength >= bits) {
        throw RangeError('Branch at $pc cannot reach ${label.offset}.');
      }
      _words.setWord(
        pc,
        _words.readWord(pc) | distance.toUnsigned(bits) << (bits == 26 ? 0 : 5),
      );
    }
    return Assembly(
      TextSection.take(_words.bytes(), symbols, _refs, safepoints),
    );
  }

  void _emit(int word) => _words.word(word);

  void _registers(int opcode, int d, int n, [int m = 0]) =>
      _emit(opcode | m << 16 | n << 5 | d);

  @override
  void constant(int d, int value) {
    for (final word in a64.materialize(d, value)) {
      _emit(word);
    }
  }

  void mov(int d, int m) => _emit(a64.move(d, m));

  void add(int d, int n, int m) => _emit(a64.addRegisters(d, n, m));
  void sub(int d, int n, int m) => _emit(a64.subRegisters(d, n, m));
  void cmp(int n, int m) => _emit(a64.compareRegisters(n, m));
  void cmpImmediate(int n, int value) {
    final immediate = a64.addImmediateOf(value);
    if (immediate == null) throw RangeError.value(value);
    _emit(a64.compareConstant(n, immediate));
  }

  /// An ADD or SUB for each nonzero 12-bit part of the magnitude.
  void addSigned(int d, int n, int value) {
    if (value.abs() >= 1 << 24) throw RangeError.value(value);
    final size = value.abs(), low = size & 0xfff, high = size >> 12;
    if (high != 0) {
      _emit(
        a64.addConstant(d, n, (bits: high, shifted: true, negative: value < 0)),
      );
      if (low == 0) return;
      n = d;
    }
    _emit(
      a64.addConstant(d, n, (bits: low, shifted: false, negative: value < 0)),
    );
  }

  void lslImmediate(int d, int n, int count) =>
      _emit(a64.shiftLeft(d, n, count));
  void lsrImmediate(int d, int n, int count) =>
      _emit(a64.shiftRight(d, n, count));
  void andImmediate(int d, int n, int value) =>
      _emit(a64.Logic.and.immediate(d, n, a64.maskOf(value)!));

  void floatToBits(int d, int n) => _emit(a64.move(d, n + a64.d0));

  static int _scaled(AccessWidth width, int offset) {
    if (offset % width.bytes != 0 || offset ~/ width.bytes >>> 12 != 0) {
      throw RangeError.value(offset, 'offset');
    }
    return offset ~/ width.bytes;
  }

  void load(int t, int n, int offset) => loadWidth(.word, t, n, offset);
  void store(int t, int n, int offset) => storeWidth(.word, t, n, offset);

  /// LDP of two words.
  void loadPair(int t, int u, int n, int offset) =>
      _emit(a64.pair(t, u, n, offset ~/ 8, load: true));

  /// Loads clear the bytes above [width], and stores leave them out.
  void loadWidth(AccessWidth width, int t, int n, int offset) =>
      _emit(a64.loadSized(t, n, width.bytes, _scaled(width, offset)));
  void storeWidth(AccessWidth width, int t, int n, int offset) =>
      _emit(a64.storeSized(t, n, width.bytes, _scaled(width, offset)));

  /// The place is [m] bytes from [n].
  void loadWidthAt(AccessWidth width, int t, int n, int m) =>
      _emit(a64.atIndex(t, n, m, width.bytes, load: true));
  void storeWidthAt(AccessWidth width, int t, int n, int m) =>
      _emit(a64.atIndex(t, n, m, width.bytes, load: false));

  /// The low byte of [n] in each of the 16 lanes.
  void repeatByte(int d, int n) => _registers(0x4e010c00, d, n);

  /// LDP or STP of two 128-bit registers.
  void vectorPair(int t, int u, int n, int offset, {required bool load}) =>
      _emit(
        (load ? 0xad400000 : 0xad000000) |
            (offset ~/ 16 & 127) << 15 |
            u << 10 |
            n << 5 |
            t,
      );

  /// LDUR or STUR of a 128-bit register at a signed byte displacement.
  void vector(int t, int n, int offset, {required bool load}) {
    if (offset.bitLength >= 9) throw RangeError.value(offset, 'offset');
    _registers((load ? 0x3cc00000 : 0x3c800000) | (offset & 511) << 12, t, n);
  }

  void pushFrame() => _emit(a64.pushFrame);
  void popFrame() => _emit(a64.popFrame);
  void callRegister(int n) => _emit(a64.callRegister(n));
  void jumpRegister(int n) => _emit(a64.jumpRegister(n));
  void ret() => _emit(a64.returnToLink);

  @override
  void breakpoint() => _emit(a64.breakpoint);

  /// How many words of 4 bytes [zeroLine] clears, as a power of two, or more
  /// than 15 if it may not be used.
  void readZeroLine(int d) => _emit(0xd53b00e0 | d); // mrs x[d], dczid_el0
  void zeroLine(int n) => _emit(0xd50b7420 | n); // dc zva, x[n]

  void writeThreadPointer(int t) =>
      _emit(0xd51bd040 | t); // msr tpidr_el0, x[t]

  void supervisorCall() => _emit(0xd4000001); // svc #0

  /// The Linux synchronization word is 32 bits on both target ABIs.
  void loadAcquireExclusive(int t, int n) => _registers(0x885ffc00, t, n);

  void storeReleaseExclusive(int status, int t, int n) =>
      _registers(0x8800fc00, t, n, status);

  void clearExclusive() => _emit(0xd5033f5f);

  void call(String symbol) {
    _refs.add(Relocation(offset, .call26, symbol));
    _emit(a64.call(0));
  }

  void tailCall(String symbol) {
    _refs.add(Relocation(offset, .call26, symbol));
    _emit(a64.branch(0));
  }

  void address(int d, String symbol) =>
      _emitAt(symbol, d, a64.addImmediate(d, d, 0));

  /// The [instruction] adds the place of [symbol] in its page to [base].
  void _emitAt(String symbol, int base, int instruction) {
    _refs.add(Relocation(offset, .page21, symbol));
    _emit(a64.pageAddress(base));
    _refs.add(Relocation(offset, .pageOffset12, symbol));
    _emit(instruction);
  }

  @override
  void jump(CodeLabel label) {
    _branches.add((offset, label, 26));
    _emit(a64.branch(0));
  }

  void jumpIfZero(int t, CodeLabel label, {bool isZero = true}) {
    _branches.add((offset, label, 19));
    _emit(a64.branchIfZero(t, 0, ifNonzero: !isZero));
  }

  void _jumpUnlessBit(int t, int bit, CodeLabel label) {
    _branches.add((offset, label, 14));
    _emit(a64.branchOnBit(t, bit, 0, set: false));
  }

  void jumpIf(a64.Condition condition, CodeLabel label) {
    _branches.add((offset, label, 19));
    _emit(a64.branchIf(condition, 0));
  }
}

/// An `adr` whose result is dropped has the distance to the handler.
const CatchMark arm64CatchMark = (
  mask: 0xff00001f,
  bits: 0x1000001f,
  left: 40,
  // Two of the bits for the register, which are ones, stay below.
  right: 43,
  after: -3,
);

/// The preserved registers, in the order in which a frame saves some of them.
final _preserved = [
  for (var r = 19; r < 28; r++) r,
  for (var r = a64.d0 + 8; r < a64.d0 + 16; r++) r,
];

/// The words that [enterC] keeps.
final arm64BankWords = _preserved.length;

/// Throws the value in x0. [search] receives the address after the call, the
/// frame record there, [unwindEntries] and where the code starts. It gives the
/// address and the frame record of the handler, and zero. Or it gives the place
/// of the registers that a frame on the way saved, that frame and which they
/// are. They are loaded, and the search goes on from the next frame. The program
/// saves those in [saved].
/// Most throws are caught by the caller, whose call is known by its mark if it is
/// in the code from [anchor] on. An isolate has [caughtObject] at [caught], if
/// there are several.
Fragment arm64Throw(
  String symbol, {
  required String search,
  required int saved,
  required String anchor,
  required int? caught,
}) {
  const at = 0, record = 1, bits = 2;
  final far = CodeLabel(), again = CodeLabel();
  final leave = CodeLabel(), next = CodeLabel();
  final a = Arm64Assembler()
    .._catchInCaller(far, anchor: anchor, caught: caught)
    ..bind(far);
  final enteredAt = a.offset;
  a
    ..mov(at, a64.link)
    ..mov(record, a64.frame)
    ..pushFrame()
    .._emit(a64.addImmediate(a64.frame, a64.sp, 0))
    ..bind(again)
    ..address(2, unwindEntries)
    ..address(3, anchor)
    ..call(search);
  if (saved != 0) a.jumpIfZero(bits, leave, isZero: false);
  a
    ..mov(a64.frame, record)
    ..jumpRegister(at);
  if (saved != 0) {
    a.bind(leave);
    for (final (place, index) in restoreOrder(saved).indexed) {
      final skip = CodeLabel();
      if (mayEndAt(place)) {
        a
          ..cmpImmediate(bits, 1 << index)
          ..jumpIf(.lo, next);
      }
      a
        .._jumpUnlessBit(bits, index, skip)
        .._emit(a64.loadAndAdvance(_preserved[index], at))
        ..bind(skip);
    }
    a
      ..bind(next)
      ..loadPair(record, at, record, 0)
      ..jump(again);
  }
  final text = a.finish().text;
  return Fragment.assembled(
    symbol,
    text,
    frames: [
      CodeFrame(enteredAt, text.bytes.length, const [
        SaveStep(12, a64.frame, second: a64.link, moved: 16),
        RecordStep(16, 0),
      ]),
    ],
  );
}

/// [throwOutward], which goes on as [thrower] would in the caller.
Fragment arm64ThrowOutward(String symbol, {required String thrower}) {
  final a = Arm64Assembler()
    ..loadPair(a64.frame, a64.link, a64.frame, 0)
    ..tailCall(thrower);
  return Fragment.assembled(symbol, a.finish().text);
}

const _record = 17;

/// [enterC] with the record in x17. It leaves no frame, so that C returns to
/// the program. [suspended] is where an isolate has the link, if there are
/// several. [leaves] tells whether C can leave its functions.
Fragment arm64EnterC(
  String symbol, {
  required int? suspended,
  required bool leaves,
}) {
  // C receives nothing in x9.
  const link = 9;
  final a = Arm64Assembler();
  final (base, at) = a._link(link, suspended);
  a
    ..load(16, base, at)
    ..store(16, _record, 0)
    .._emit(a64.addImmediate(16, _record, 8))
    ..store(16, base, at)
    .._emit(a64.pair(a64.frame, a64.link, _record, 1, load: false));
  if (leaves) {
    a
      .._bank(load: false)
      .._emit(a64.addImmediate(16, a64.sp, 0))
      ..store(16, _record, 8 * (noted + arm64BankWords));
  }
  a
    ..load(16, _record, 8 * (noted - 1))
    ..jumpRegister(16);
  return Fragment.assembled(symbol, a.finish().text);
}

/// [returnFromC].
Fragment arm64ReturnFromC(String symbol, {required int? suspended}) {
  final a = Arm64Assembler();
  final (base, at) = a._link(_record, suspended);
  a
    ..load(_record, base, at)
    .._emit(a64.subImmediate(_record, _record, 8))
    .._bank(load: true)
    ..loadPair(a64.frame, a64.link, _record, 8)
    ..load(16, _record, 8 * (noted + arm64BankWords))
    .._emit(a64.addImmediate(a64.sp, 16, 0))
    ..constant(0, 0)
    ..ret();
  return Fragment.assembled(symbol, a.finish().text);
}

extension on Arm64Assembler {
  /// Goes on at the handler of the call that returns to the link, or leads to
  /// [far] where the call has no mark or is not in the code from [anchor] on.
  void _catchInCaller(
    CodeLabel far, {
    required String anchor,
    required int? caught,
  }) {
    const at = 1, other = 2, bits = 3;
    if (caught == null) {
      _emitAt(caughtObject, other, a64.storeSized(0, other, 8, 0));
    } else {
      store(0, 28, caught);
    }
    // The upper half of the word is zero.
    final mask = arm64CatchMark.mask;
    address(at, anchor);
    sub(at, a64.link, at);
    _emitAt(unwindEntries, other, a64.loadSized(other, other, 4, 0));
    cmp(at, other);
    jumpIf(.hi, far);
    loadWidth(.word32, at, a64.link, 0);
    andImmediate(other, at, mask << 32 | mask);
    constant(bits, arm64CatchMark.bits);
    cmp(other, bits);
    jumpIf(.ne, far);
    _emit(a64.signedField(at, at, 5, 19));
    _emit(a64.addRegisters(at, a64.link, at, 2));
    jumpRegister(at);
  }

  /// Where the link of the suspended frames is. May form an address in
  /// [scratch].
  (int base, int offset) _link(int scratch, int? suspended) {
    if (suspended != null) return (28, suspended);
    address(scratch, suspendedFrames);
    return (scratch, 0);
  }

  /// Moves the preserved registers to or from the record.
  void _bank({required bool load}) {
    void pair(int t, int u, int at) =>
        _emit(a64.pair(t, u, _record, noted + at, load: load));

    for (var i = 0; i < 8; i += 2) {
      pair(19 + i, 20 + i, i);
      pair(a64.d0 + 8 + i, a64.d0 + 9 + i, 9 + i);
    }
    _emit((load ? a64.loadWord : a64.store)(27, _record, noted + 8));
  }
}

/// [compareExchange] for every ARMv8-A processor. LSE has one instruction for
/// it.
Fragment arm64CompareExchange(String symbol) {
  final a = Arm64Assembler();
  a64.exchangeWord(lse: false).forEach(a._emit);
  a.ret();
  return Fragment.assembled(symbol, a.finish().text);
}

/// The [trampolines]: ADR, LDR and BR for each.
Fragment arm64Trampolines(String symbol) {
  final a = Arm64Assembler();
  for (var i = 0; i < trampolineCount; i++) {
    const step = trampolineDataBytes - trampolineBytes;
    a
      .._emit(a64.nearAddress(15, trampolineDistance + step * i))
      ..load(16, 15, 0)
      ..jumpRegister(16);
  }
  return Fragment.assembled(symbol, a.finish().text);
}
