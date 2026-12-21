import 'package:dartc_isa/dartc_isa.dart';
import 'package:dartc_object/dartc_object.dart';

import 'src/allocation.dart' show preservedWords;
import 'src/encoding.dart' as a64;

export 'src/encoding.dart' show Condition;

/// Advanced SIMD instructions by lane arrangement.
enum Neon(final int opcode) {
  fadd4s(0x4e20d400),
  fsub4s(0x4ea0d400),
  fmul4s(0x6e20dc00),
  fdiv4s(0x6e20fc00),
  fadd2d(0x4e60d400),
  fsub2d(0x4ee0d400),
  fmul2d(0x6e60dc00),
  fdiv2d(0x6e60fc00),
  fsqrt4s(0x6ea1f800),
  fsqrt2d(0x6ee1f800),
  add4s(0x4ea08400),
  sub4s(0x6ea08400),
  and(0x4e201c00),
  orr(0x4ea01c00),
  eor(0x6e201c00),
  bic(0x4e601c00),
  mvn(0x6e205800),
  fcmeq4s(0x4e20e400),
  fcmgt4s(0x6ea0e400),
  fcmge4s(0x6e20e400),
  fcmgt2d(0x6ee0e400),
  cmeq4s(0x6ea08c00),
  cmgt4s(0x4ea03400),
  dup16b(0x4e010c00),
  dup4s(0x4e040400),
  neg4s(0x6ea0b800),
  sshl4s(0x4ea04400),
  ushl4s(0x6ea04400),
}

/// A64 instructions on physical registers. X and SIMD registers are each
/// numbered from zero. Memory displacements and code positions are in bytes.
final class Arm64Assembler([super.calls]) extends Assembler {
  static const frame = a64.frame, stack = a64.sp;
  final _words = CodePages();
  final _branches = <(int, CodeLabel, int)>[];
  final _refs = <Relocation>[];

  @override
  List<int> get preserved => preservedWords;

  @override
  int get offset => _words.length;

  @override
  Assembly finish([Map<String, int> symbols = const {}]) {
    var layout = CallLayout.expand(this, _words, symbols, _refs, x64: false);
    if (layout != null) {
      final at = layout.offset;
      for (final (pc, label, bits) in _branches) {
        if (((at(label.offset) - at(pc)) >> 2).bitLength >= bits) {
          layout = null;
          break;
        }
      }
    }
    final words = layout?.code ?? _words;
    int position(int pc) => layout?.offset(pc) ?? pc;
    for (final (at, label, bits) in _branches) {
      final pc = position(at);
      final distance = (position(label.offset) - pc) >> 2;
      if (distance.bitLength >= bits) {
        throw RangeError('Branch at $at cannot reach ${label.offset}.');
      }
      words.setWord(
        pc,
        words.readWord(pc) | distance.toUnsigned(bits) << (bits == 19 ? 5 : 0),
      );
    }
    if (layout != null) {
      return layout.finish(words.bytes(), symbols, safepoints);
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
    if (d != 31 && literalOf(d) == value) return;
    for (final word in a64.materialize(d, value)) {
      _emit(word);
    }
    noteLiteral(d, value);
  }

  @override
  void mov(int d, int m) {
    _emit(a64.move(d, m));
    if (d != 31) noteResultMove(offset - 4, d, m);
  }

  void add(int d, int n, int m) => _emit(a64.addRegisters(d, n, m));
  void sub(int d, int n, int m) => _emit(a64.subRegisters(d, n, m));
  void mul(int d, int n, int m) => _emit(a64.multiply(d, n, m));
  void msub(int d, int n, int m, int a) {
    final before = offset;
    _emit(a64.subtractProduct(d, n, m, a));
    keepLiteral(before, d);
  }

  void sdiv(int d, int n, int m) {
    if (d != 31 && n != 31 && m != 31 && n != d && m != d) {
      final divisor = literalOf(m);
      if (reciprocal(divisor) case (final factor, final bits)) {
        if (maskOf(factor - 1) case final mask?) {
          _registers(0xb2000000 | mask << 10, d, 31);
          addSigned(d, d, 1);
        } else {
          constant(d, factor);
        }
        _registers(0x9b407c00, d, n, d);
        if (factor < 0) add(d, d, n);
        if (bits > 0) asrImmediate(d, d, bits);
        _registers(0xcb80fc00, d, d, n);
        noteLiteral(m, divisor!);
        return;
      }
    }
    _registers(0x9ac00c00, d, n, m);
  }

  void subExtended(int d, int n, int m) => _registers(0xcb206000, d, n, m);
  void and(int d, int n, int m) {
    if (d == n && _shiftedAnd(d, m) || d == m && _shiftedAnd(d, n)) return;
    _emit(a64.Logic.and.registers(d, n, m));
  }

  // The mask is still in a register and no label splits ASR from its
  // only consumer. Read the original source and replace the shift in place.
  bool _shiftedAnd(int d, int m) {
    if (d == 31 || m == 31 || d == m || literalOf(m) == null) return false;
    final at = offset - 4;
    final word = _words.readWord(at);
    if ((word & 0xffc0fc1f) != (0x9340fc00 | d)) return false;
    final source = (word >> 5) & 31;
    final shift = (word >> 16) & 63;
    _words.setWord(at, 0x8a800000 | source << 16 | shift << 10 | m << 5 | d);
    return true;
  }

  void orr(int d, int n, int m) => _emit(a64.Logic.orr.registers(d, n, m));
  void eor(int d, int n, int m) => _emit(a64.Logic.eor.registers(d, n, m));
  void lsl(int d, int n, int m) => _emit(a64.shiftLeftRegister(d, n, m));
  void lsr(int d, int n, int m) => _registers(0x9ac02400, d, n, m);
  void asr(int d, int n, int m) => _registers(0x9ac02800, d, n, m);
  void trailingZeros(int d, int n) {
    _emit(a64.reverseBits(d, n));
    _emit(a64.leadingZeros(d, d));
  }

  void cmp(int n, int m) => _emit(a64.compareRegisters(n, m));
  void cset(int d, a64.Condition condition) => _emit(a64.setIf(d, condition));
  static bool isSmall(int value) => value > -4096 && value < 4096;

  void cmpImmediate(int n, int value) {
    if (!isSmall(value)) throw RangeError.value(value);
    _emit(
      value < 0
          ? a64.compareNegated(n, -value)
          : a64.compareImmediate(n, value),
    );
  }

  /// Subtract an unsigned 12-bit value and set NZCV from the result.
  void subsImmediate(int d, int n, int value) {
    if (value < 0 || value >= 4096) throw RangeError.value(value);
    _emit(a64.settingAddFlags(a64.subImmediate(d, n, value)));
  }

  static bool isAddable(int value) => value > -(1 << 24) && value < 1 << 24;

  /// An ADD or SUB for each nonzero 12-bit part of the magnitude.
  void addSigned(int d, int n, int value) {
    if (!isAddable(value)) throw RangeError.value(value);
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

  static int _shift(int n) => RangeError.checkValueInInterval(n, 0, 63);
  void addScaled(int d, int n, int m, int shift) =>
      _emit(a64.addRegisters(d, n, m) | _shift(shift) << 10);
  void lslImmediate(int d, int n, int count) =>
      _emit(a64.shiftLeft(d, n, _shift(count)));
  void lsrImmediate(int d, int n, int count) =>
      _emit(a64.shiftRight(d, n, _shift(count)));
  void asrImmediate(int d, int n, int count) {
    final before = offset;
    _registers(0x9340fc00 | _shift(count) << 16, d, n);
    keepLiteral(before, d);
  }

  /// The N, immr and imms fields of a logical immediate. Rotate the first
  /// circular run of ones to bit zero. The next run gives the period.
  static int? maskOf(int value) {
    if (value == 0 || value == -1) return null;
    int first(int bits) => ((bits & -bits) - 1).bitLength;
    int rotate(int n) => value >>> n | value << (64 - n);
    final start = first(value & ~(value << 1 | value >>> 63));
    final runs = rotate(start);
    final ones = first(~runs);
    final rest = runs & (runs + 1);
    final size = rest == 0 ? 64 : first(rest);
    if (size & (size - 1) != 0 || rotate(size) != value) return null;
    final rotation = -start & (size - 1);
    return (size == 64 ? 1 << 12 : 0) |
        rotation << 6 |
        (-2 * size & 63) |
        (ones - 1);
  }

  void _logical(a64.Logic op, int d, int n, int value) {
    final mask = maskOf(value);
    if (mask == null) throw ArgumentError.value(value, 'value');
    if (op == .and && d == n) {
      if (registerForLiteral(value) case final m? when _shiftedAnd(d, m)) {
        return;
      }
    }
    _emit(op.immediate(d, n, mask));
  }

  void andImmediate(int d, int n, int value) => _logical(.and, d, n, value);
  void orrImmediate(int d, int n, int value) => _logical(.orr, d, n, value);
  void eorImmediate(int d, int n, int value) => _logical(.eor, d, n, value);

  void fadd(int d, int n, int m) =>
      _emit(a64.binaryDouble(.add, d + a64.d0, n + a64.d0, m + a64.d0));
  void fsub(int d, int n, int m) =>
      _emit(a64.binaryDouble(.subtract, d + a64.d0, n + a64.d0, m + a64.d0));
  void fmul(int d, int n, int m) =>
      _emit(a64.binaryDouble(.multiply, d + a64.d0, n + a64.d0, m + a64.d0));
  void fdiv(int d, int n, int m) =>
      _emit(a64.binaryDouble(.divide, d + a64.d0, n + a64.d0, m + a64.d0));
  void fneg(int d, int n) => _registers(0x1e614000, d, n);
  void fsqrt(int d, int n) => _emit(a64.sqrtDouble(d + a64.d0, n + a64.d0));
  void fmov(int d, int n) => _emit(a64.move(d + a64.d0, n + a64.d0));
  void fcmp(int n, int m) => _registers(0x1e602000, 0, n, m);
  void intToFloat(int d, int n) => _emit(a64.signedToDouble(d + a64.d0, n));
  void floatToInt(int d, int n) => _registers(0x9e780000, d, n);
  void bitsToFloat(int d, int n) => _emit(a64.move(d + a64.d0, n));
  void floatToBits(int d, int n) => _emit(a64.move(d, n + a64.d0));

  static bool reaches(Access width, int offset) =>
      offset >= 0 && offset % width.bytes == 0 && offset < width.bytes * 4096;

  static int _scaled(Access width, int offset) {
    if (!reaches(width, offset)) throw RangeError.value(offset, 'offset');
    return offset ~/ width.bytes;
  }

  void load(int t, int n, int offset, {bool float = false}) =>
      _emit(a64.loadWord(float ? t + a64.d0 : t, n, _scaled(.i64, offset)));
  void store(int t, int n, int offset, {bool float = false}) {
    _emit(a64.store(float ? t + a64.d0 : t, n, _scaled(.i64, offset)));
    noteResultStore(this.offset - 4, n, offset);
  }

  static bool pairReaches(int offset) =>
      offset % 8 == 0 && offset >= -512 && offset < 512;

  void pair(
    int t,
    int u,
    int n,
    int offset, {
    required bool load,
    required bool float,
  }) {
    if (!pairReaches(offset)) throw RangeError.value(offset, 'offset');
    final bank = float ? a64.d0 : 0;
    _emit(a64.pair(t + bank, u + bank, n, offset ~/ 8, load: load));
  }

  /// Advance past a pair of 64-bit words, or step back to the preceding
  /// pair before accessing it. The base is distinct from either value.
  void stepPair(
    int t,
    int u,
    int n, {
    required bool load,
    required bool backward,
  }) {
    assert(t != n && u != n && (!load || t != u));
    _emit(
      a64.pair(
        t,
        u,
        n,
        backward ? -2 : 2,
        load: load,
        writeback: backward ? .before : .after,
      ),
    );
  }

  /// As [stepPair] for one byte.
  void stepByte(int t, int n, {required bool load, required bool backward}) {
    assert(t != n);
    _emit(
      a64.indexed(
        t,
        n,
        backward ? -1 : 1,
        load: load,
        before: backward,
        byte: true,
      ),
    );
  }

  static int _bank(Access width) =>
      width == .f32 || width == .f64 ? 1 << 26 : 0;
  static int _load(Access width, int t, int n, int scaled) =>
      a64.loadSized(
        t,
        n,
        width.bytes,
        scaled,
        signed: width == .i8 || width == .i16 || width == .i32,
      ) |
      _bank(width);

  void loadWidth(Access width, int t, int n, int offset) {
    _emit(_load(width, t, n, _scaled(width, offset)));
    if (width == .f32) _registers(0x1e22c000, t, t);
  }

  static int _indexed(int word, int m, bool scaled) =>
      word & ~(1 << 24) | 0x206800 | (scaled ? 1 << 12 : 0) | m << 16;

  void loadWidthAt(
    Access width,
    int t,
    int n,
    int m, {
    required bool isScaled,
  }) {
    _emit(_indexed(_load(width, t, n, 0), m, isScaled));
    if (width == .f32) _registers(0x1e22c000, t, t);
  }

  void storeIndexed(int t, int n, int m, {bool float = false}) =>
      _emit(_indexed(a64.store(float ? t + a64.d0 : t, n, 0), m, false));

  void storeByteAt(int t, int n, int m) =>
      _emit(a64.byteAtIndex(t, n, m, load: false));

  void storeWidth(
    Access width,
    int t,
    int n,
    int offset, {
    required int scratch,
  }) {
    final scaled = _scaled(width, offset);
    if (width == .f32) {
      _registers(0x1e624000, scratch, t);
      t = scratch;
    }
    _emit(a64.storeSized(t, n, width.bytes, scaled) | _bank(width));
    if (width.bytes == 8) noteResultStore(this.offset - 4, n, offset);
  }

  void neon(Neon op, int d, int n, [int m = 0]) =>
      _registers(op.opcode, d, n, m);

  /// STR of a 128-bit register at [n] plus an optional byte index.
  void storeVector(int t, int n, {int? index}) =>
      _registers(index == null ? 0x3d800000 : 0x3ca06800, t, n, index ?? 0);

  static bool vectorReaches(int offset) => offset.bitLength < 9;

  /// LDUR or STUR of a 128-bit register at a signed byte displacement.
  void vector(int t, int n, int offset, {required bool load}) {
    if (!vectorReaches(offset)) throw RangeError.value(offset, 'offset');
    _registers((load ? 0x3cc00000 : 0x3c800000) | (offset & 511) << 12, t, n);
  }

  void pushQ(int t) => _emit(0x3c9f0fe0 | t);
  void popQ(int t) => _emit(0x3cc107e0 | t);
  void pushFrame() => _emit(a64.pushFrame);
  void popFrame() => _emit(a64.popFrame);
  void callRegister(int n) => _emit(a64.callRegister(n));
  void jumpRegister(int n) => _registers(0xd61f0000, 0, n);
  @override
  void ret() => _emit(a64.returnToLink);

  @override
  void breakpoint() => _emit(0xd4200020);

  void supervisorCall() => _emit(0xd4000001); // svc #0

  /// The Linux synchronization word is 32 bits on both target ABIs.
  void loadAcquireExclusive32(int t, int n) => _registers(0x885ffc00, t, n);

  void storeReleaseExclusive32(int status, int t, int n) =>
      _registers(0x8800fc00, t, n, status);

  void clearExclusive() => _emit(0xd5033f5f);

  @override
  void call(String symbol) {
    noteRequest(symbol, 1, 0, 4);
    _refs.add(Relocation(offset, .call26, symbol));
    _emit(a64.call(0));
  }

  /// Branch to another fragment without writing the link register.
  void tailCall(String symbol) {
    _refs.add(Relocation(offset, .call26, symbol));
    _emit(a64.branch(0));
  }

  void address(int d, String symbol) {
    _refs.add(Relocation(offset, .page21, symbol));
    _emit(a64.pageAddress(d));
    _refs.add(Relocation(offset, .pageOffset12, symbol));
    _emit(a64.addImmediate(d, d, 0));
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

  void jumpIf(a64.Condition condition, CodeLabel label, {bool holds = true}) {
    _branches.add((offset, label, 19));
    _emit(a64.branchIf(holds ? condition : condition.inverse, 0));
  }
}

/// A shared atomic increment for targets that can run on either Armv8.0 or
/// LSE hardware. The process sets [capabilities] before publishing any
/// entry that may call this function. Both paths return the old word in x0.
Fragment arm64Ticket(
  String symbol, {
  required String capabilities,
  required int lseMask,
}) {
  final fallback = CodeLabel();
  final a = Arm64Assembler()
    ..address(3, capabilities)
    ..load(3, 3, 0)
    ..andImmediate(3, 3, lseMask)
    ..jumpIfZero(3, fallback);
  a64.takeTicket(lse: true).forEach(a._emit);
  a
    ..ret()
    ..bind(fallback);
  a64.takeTicket(lse: false).forEach(a._emit);
  a.ret();
  return Fragment.assembled(symbol, a.finish().text);
}
