import 'package:dartc_isa/dartc_isa.dart';
import 'package:dartc_object/dartc_object.dart';

import 'src/encoding.dart' as a64;
import 'src/allocation.dart' show preservedWords;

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
  dup4s(0x4e040400),
  neg4s(0x6ea0b800),
  sshl4s(0x4ea04400),
  ushl4s(0x6ea04400),
}

/// A64 instructions on physical registers. X and SIMD registers are each
/// numbered from zero. Memory displacements and code positions are in bytes.
final class Arm64Assembler() extends Assembler {
  static const frame = a64.frame, stack = a64.sp;
  final _words = CodePages();
  final _branches = <(int, CodeLabel, int)>[];
  final _refs = <Relocation>[];

  @override
  int get offset => _words.length;

  @override
  Assembly finish([Map<String, int> symbols = const {}]) {
    endSection();
    for (final (at, label, bits) in _branches) {
      final distance = (label.offset - at) >> 2;
      if (distance.bitLength >= bits) {
        throw RangeError('Branch at $at cannot reach ${label.offset}.');
      }
      _words.setWord(
        at,
        _words.readWord(at) | distance.toUnsigned(bits) << (bits == 19 ? 5 : 0),
      );
    }
    return Assembly(
      TextSection.take(_words.bytes(), symbols, _refs),
      finalOffset: placements(),
    );
  }

  void _emit(int word) => _words.word(word);

  void _registers(int opcode, int d, int n, [int m = 0]) =>
      _emit(opcode | m << 16 | n << 5 | d);

  @override
  void constant(int d, int value) {
    if (d != 31 && literalOf(d) == value) return;
    final start = offset;
    for (final word in a64.materialize(d, value)) {
      _emit(word);
    }
    noteLiteral(d, value, move: start);
  }

  @override
  void mov(int d, int m) {
    final before = offset;
    _emit(a64.move(d, m));
    if (d != a64.zero) resultMove(d, m, before);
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
    _registers(0x8a000000, d, n, m);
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

  void orr(int d, int n, int m) => _emit(a64.orRegisters(d, n, m));
  void eor(int d, int n, int m) => _emit(a64.xorRegisters(d, n, m));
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

  void _logical(int opcode, int d, int n, int value) {
    final mask = maskOf(value);
    if (mask == null) throw ArgumentError.value(value, 'value');
    if (opcode == 0x92000000 && d == n) {
      if (registerForLiteral(value) case final m? when _shiftedAnd(d, m)) {
        return;
      }
    }
    _registers(opcode | mask << 10, d, n);
  }

  void andImmediate(int d, int n, int value) =>
      _logical(0x92000000, d, n, value);
  void orrImmediate(int d, int n, int value) =>
      _logical(0xb2000000, d, n, value);
  void eorImmediate(int d, int n, int value) =>
      _logical(0xd2000000, d, n, value);

  void fadd(int d, int n, int m) => _registers(0x1e602800, d, n, m);
  void fsub(int d, int n, int m) => _registers(0x1e603800, d, n, m);
  void fmul(int d, int n, int m) => _registers(0x1e600800, d, n, m);
  void fdiv(int d, int n, int m) => _registers(0x1e601800, d, n, m);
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
    if (!float && _initialize(t, n, offset)) return;
    _emit(a64.store(float ? t + a64.d0 : t, n, _scaled(.i64, offset)));
  }

  @override
  void storeResult(int source, int field) => store(source, 0, field);

  bool _initialize(int t, int n, int field) {
    final at = initialStore(t, n, field, preservedWords);
    if (at == null) return false;
    if (field == 8) {
      _words.setWord(at, a64.pair(0, t, 1, 0, load: false));
    } else {
      _words.setWord(at + 4, a64.store(t, 1, 2));
    }
    return true;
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

  void storeWidth(
    Access width,
    int t,
    int n,
    int offset, {
    required int scratch,
  }) {
    if (width == .i64 && _initialize(t, n, offset)) return;
    final scaled = _scaled(width, offset);
    if (width == .f32) {
      _registers(0x1e624000, scratch, t);
      t = scratch;
    }
    _emit(a64.storeSized(t, n, width.bytes, scaled) | _bank(width));
  }

  void neon(Neon op, int d, int n, [int m = 0]) =>
      _registers(op.opcode, d, n, m);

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
  void ret() {
    _emit(a64.returnToLink);
    emitMisses();
  }

  @override
  void breakpoint() => _emit(0xd4200020);

  /// The argument and result share x0. Keep the tag intact on a miss.
  int reserve(String symbol, int cursor, int limit, bool two) {
    final miss = CodeLabel();
    load(1, 28, cursor);
    load(2, 28, limit);
    addSigned(3, 1, two ? 24 : 16);
    cmp(3, 2);
    jumpIf(.hi, miss);
    store(3, 28, cursor);
    final initial = _words.length;
    pair(0, 31, 1, 0, load: false, float: false);
    if (two) store(31, 1, 16);
    mov(0, 1);
    return callOnMiss(symbol, miss, initial, two);
  }

  @override
  void call(String symbol) {
    _refs.add(Relocation(offset, .call26, symbol));
    _emit(a64.call(0));
  }

  @override
  void callWithLength(String symbol, Map<int, String> targets) {
    final target = foldArgument(1, 4, targets);
    if (target == null) return call(symbol);
    _words.setWord(offset - 4, a64.call(0));
    _refs.add(Relocation(offset - 4, .call26, target));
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
    emitMisses();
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
