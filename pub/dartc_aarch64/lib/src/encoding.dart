/// Encodings of the A64 instructions this backend selects, on 64-bit
/// registers. [Arm A64 instruction set](https://developer.arm.com/documentation/ddi0602/latest)
library;

import 'dart:typed_data';

import 'package:dartc_ir/ssa.dart' show FloatArithmetic, ProductMode, Rounding;

/// Both emitters write instruction words in little-endian order.
Uint8List instructionBytes(List<int> words) {
  final code = ByteData(words.length * 4);
  for (final (i, word) in words.indexed) {
    code.setUint32(i * 4, word, .little);
  }
  return code.buffer.asUint8List();
}

/// Register 31 is the stack pointer or zero, depending on the instruction.
const sp = 31, zero = 31, frame = 29, link = 30;

/// Floating-point registers follow the 32 general-purpose register numbers.
const d0 = 32;

int rotateRight(int d, int n, int bits) =>
    0x93c00000 | n << 16 | bits << 10 | n << 5 | d;

/// ROR of the low half of the register, with zeros above.
int rotateRightLow(int d, int n, int bits) =>
    0x13800000 | n << 16 | bits << 10 | n << 5 | d;

int reverseBits(int d, int n) => 0xdac00000 | n << 5 | d;

/// REV of the whole register, or of its low half with zeros above.
int reverseBytes(int d, int n, {required bool whole}) =>
    (whole ? 0xdac00c00 : 0x5ac00800) | n << 5 | d;

int leadingZeros(int d, int n) => 0xdac01000 | n << 5 | d;

/// Count the eight bytes in parallel and add them in the low lane.
List<int> population(int d, int n, int scratch) {
  final v = scratch - d0;
  return [
    move(scratch, n),
    0x0e205800 | v << 5 | v, // CNT V.8B, V.8B
    0x0e31b800 | v << 5 | v, // ADDV B, V.8B
    0x0e013c00 | v << 5 | d, // UMOV W, V.B[0]
  ];
}

int convertFloat(int d, int n, {required bool narrow}) =>
    (narrow ? 0x1e624000 : 0x1e22c000) | (n - d0) << 5 | (d - d0);

int sqrtDouble(int d, int n) => 0x1e61c000 | (n - d0) << 5 | (d - d0);
int roundDouble(Rounding direction, int d, int n) =>
    switch (direction) {
      .down => 0x1e654000,
      .up => 0x1e64c000,
      .towardZero => 0x1e65c000,
      .nearest => 0x1e664000, // FRINTA
    } |
    (n - d0) << 5 |
    (d - d0);
int negateDouble(int d, int n) => 0x1e614000 | (n - d0) << 5 | (d - d0);
int absoluteDouble(int d, int n) => 0x1e60c000 | (n - d0) << 5 | (d - d0);
int doubleToSigned(Rounding direction, int d, int n) =>
    switch (direction) {
      .down => 0x9e700000,
      .up => 0x9e680000,
      .towardZero => 0x9e780000,
      .nearest => 0x9e640000, // FCVTAS
    } |
    (n - d0) << 5 |
    d;
int compareDoubles(int n, int m) => 0x1e602000 | (m - d0) << 16 | (n - d0) << 5;
int signedToDouble(int d, int n) => 0x9e620000 | n << 5 | (d - d0);

int productDouble(ProductMode mode, int d, int n, int m, int a) {
  final opcode = switch (mode) {
    .accumulate => 0x1f400000, // FMADD: a + n*m
    .residual => 0x1f608000, // FNMSUB: n*m - a
  };
  return opcode | (m - d0) << 16 | (a - d0) << 10 | (n - d0) << 5 | (d - d0);
}

int binaryDouble(FloatArithmetic operation, int d, int n, int m) {
  final opcode = switch (operation) {
    .add => 0x1e602800,
    .subtract => 0x1e603800,
    .multiply => 0x1e600800,
    .divide => 0x1e601800,
  };
  return opcode | (m - d0) << 16 | (n - d0) << 5 | (d - d0);
}

/// Conditions of `b.cond` and `csel` by their numbers.
enum Condition(final int bits) {
  eq(0),
  ne(1),
  hs(2),
  lo(3),
  mi(4),
  pl(5),
  vs(6),
  vc(7),
  hi(8),
  ls(9),
  ge(10),
  lt(11),
  gt(12),
  le(13);

  /// The condition that holds where this one does not.
  Condition get inverse => values[index ^ 1];

  /// Flags (NZCV) where this condition holds.
  int get flags => switch (this) {
    eq || le => 4,
    hs || hi => 2,
    mi || lt => 8,
    vs => 1,
    ne || lo || pl || vc || ls || ge || gt => 0,
  };
}

int addRegisters(int d, int n, int m, [int shift = 0]) =>
    0x8b000000 | m << 16 | shift << 10 | n << 5 | d;

enum Logic(final int code) {
  and(0),
  orr(1),
  eor(2);

  int registers(int d, int n, int m) =>
      0x8a000000 | code << 29 | m << 16 | n << 5 | d;

  int immediate(int d, int n, int mask) =>
      0x92000000 | code << 29 | mask << 10 | n << 5 | d;
}

int clearBits(int d, int n, int m) => 0x8a200000 | m << 16 | n << 5 | d;
int moveMask(int d, int mask) => Logic.orr.immediate(d, 31, mask);

int shiftLeftRegister(int d, int n, int m) => 0x9ac02000 | m << 16 | n << 5 | d;
int shiftRightRegister(int d, int n, int m) =>
    0x9ac02400 | m << 16 | n << 5 | d;
int shiftRightSignedRegister(int d, int n, int m) =>
    0x9ac02800 | m << 16 | n << 5 | d;
int complement(int d, int n) => 0xaa2003e0 | n << 16 | d;

/// An ADD or SUB shifted register with LSR instead of LSL.
int logicalRight(int word) => word | 1 << 22;

/// What the second register of arithmetic is shifted by before.
int leftBy(int bits) => bits << 10;
int rightBy(int bits, {required bool signed}) =>
    (signed ? 2 : 1) << 22 | bits << 10;

/// ADD and SUB can extend the low half of their second register, as SXTW does.
/// Other operations have no such form.
const extending = 1 << 21 | 0xc000;

int subRegisters(int d, int n, int m, [int shift = 0]) =>
    0xcb000000 | m << 16 | shift << 10 | n << 5 | d;
int multiply(int d, int n, int m) => addProduct(d, n, m, zero);
int addProduct(int d, int n, int m, int a) =>
    0x9b000000 | m << 16 | a << 10 | n << 5 | d;
int divideUnsigned(int d, int n, int m) => 0x9ac00800 | m << 16 | n << 5 | d;
int divideSigned(int d, int n, int m) => 0x9ac00c00 | m << 16 | n << 5 | d;
int multiplyHigh(int d, int n, int m, {bool signed = false}) =>
    (signed ? 0x9b407c00 : 0x9bc07c00) | m << 16 | n << 5 | d;
int subtractProduct(int d, int n, int m, int a) =>
    0x9b008000 | m << 16 | a << 10 | n << 5 | d;
int callRegister(int n) => 0xd63f0000 | n << 5;
int jumpRegister(int n) => 0xd61f0000 | n << 5;
int pageAddress(int d) => 0x90000000 | d;

int loadAcquire(int size, int t, int n) =>
    0x08dffc00 | size << 30 | n << 5 | t; // LDAR

int loadSized(int d, int n, int bytes, int scaled) =>
    storeSized(d, n, bytes, scaled) | 1 << 22;

int storeSized(int t, int n, int bytes, int scaled) =>
    0x39000000 |
    (bytes.bitLength - 1) << 30 |
    (t >= d0 ? 1 << 26 : 0) |
    scaled << 10 |
    n << 5 |
    (t & 31);

/// ADC, which also adds the carry.
int addWithCarry(int d, int n, int m) => 0x9a000000 | m << 16 | n << 5 | d;

/// Sets the S bit of a register or immediate ADD, recording NZCV.
int settingAddFlags(int add) => add | 1 << 29;

/// AND and ANDS differ only in opc, for both immediate and register forms.
int settingAndFlags(int and) => and | 3 << 29;

/// The N, immr and imms fields of a logical immediate. Rotate the first
/// circular run of ones to bit zero. The next run gives the period.
int? maskOf(int value) {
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

/// `add` of an unsigned 12-bit [value], which may be shifted by 12.
int addImmediate(int d, int n, int value, {bool shifted = false}) =>
    0x91000000 | (shifted ? 1 << 22 : 0) | value << 10 | n << 5 | d;

int subImmediate(int d, int n, int value, {bool shifted = false}) =>
    0xd1000000 | (shifted ? 1 << 22 : 0) | value << 10 | n << 5 | d;

/// The operand of an `add` or `sub` that adds a constant.
typedef AddImmediate = ({int bits, bool shifted, bool negative});

const AddImmediate noImmediate = (bits: 0, shifted: false, negative: false);

/// How an `add` or `sub` adds [constant]: 12 bits of its magnitude, which
/// may be shifted by 12, or null when no immediate encodes it.
AddImmediate? addImmediateOf(int constant) {
  final magnitude = constant.abs(), shifted = magnitude >= 4096;
  final bits = shifted ? magnitude >> 12 : magnitude;
  // The smallest integer has no magnitude in 64 bits.
  if (magnitude < 0 || bits >= 4096 || shifted && magnitude % 4096 != 0) {
    return null;
  }
  return (bits: bits, shifted: shifted, negative: constant < 0);
}

/// [n] plus the constant that [immediate] encodes.
int addConstant(int d, int n, AddImmediate immediate) => immediate.negative
    ? subImmediate(d, n, immediate.bits, shifted: immediate.shifted)
    : addImmediate(d, n, immediate.bits, shifted: immediate.shifted);

/// The exponent of a constant that is a power of two, which `lsl` multiplies
/// by and `lsr` divides by without a sign.
int? exponentOf(int constant) => constant > 0 && constant & (constant - 1) == 0
    ? constant.bitLength - 1
    : null;

int compareRegisters(int n, int m) => 0xeb000000 | m << 16 | n << 5 | zero;

/// `cmp`, or `cmn` with the negation of a constant below zero.
int compareConstant(int n, AddImmediate immediate) {
  final (:bits, :shifted, :negative) = immediate;
  final negated = (bits: bits, shifted: shifted, negative: !negative);
  return addConstant(zero, n, negated) | 1 << 29;
}

/// `ccmp` where [holds]: compares [n] with [m], and otherwise sets [flags].
int compareRegistersIf(Condition holds, int n, int m, int flags) =>
    0xfa400000 | m << 16 | holds.bits << 12 | n << 5 | flags;

/// `ccmp` or `ccmn`: the same with a constant below 32 in magnitude.
int compareConstantIf(Condition holds, int n, int value, int flags) =>
    (value < 0 ? 0xba400800 : 0xfa400800) |
    value.abs() << 16 |
    holds.bits << 12 |
    n << 5 |
    flags;

/// `fccmp` where [holds]: compares two doubles, and otherwise sets [flags].
int compareDoublesIf(Condition holds, int n, int m, int flags) =>
    0x1e600400 | (m - d0) << 16 | holds.bits << 12 | (n - d0) << 5 | flags;

/// `lsl` by [shift] bits (UBFM Xd, Xn, #(-shift mod 64), #(63 - shift)).
int shiftLeft(int d, int n, int shift) =>
    0xd3400000 | (-shift & 63) << 16 | (63 - shift) << 10 | n << 5 | d;

/// `lsr`: [n] shifted right by [shift] bits, filling with zeroes.
int shiftRight(int d, int n, int shift) =>
    0xd340fc00 | shift << 16 | n << 5 | d;

/// `ubfx`: [width] bits of [n] from bit [low]. Below zero this is `ubfiz`,
/// where [width] counts the zeroes below them.
int extractBits(int d, int n, int low, int width) =>
    0xd3400000 | (low & 63) << 16 | (low + width - 1) << 10 | n << 5 | d;

/// `asr`: [n] shifted right by [shift] bits, copying the sign bit.
int shiftRightSigned(int d, int n, int shift) =>
    0x9340fc00 | shift << 16 | n << 5 | d;

int select(int d, int n, int m, Condition condition) =>
    0x9a800000 | m << 16 | condition.bits << 12 | n << 5 | d;

/// Chooses between the doubles in [n] and [m].
int selectDouble(int d, int n, int m, Condition condition) =>
    0x1e600c00 |
    (m - d0) << 16 |
    condition.bits << 12 |
    (n - d0) << 5 |
    (d - d0);

/// CSNEG chooses n or its word-width negation.
int negateIf(int d, int n, Condition condition) =>
    0xda800400 | n << 16 | condition.inverse.bits << 12 | n << 5 | d;

/// CSINV chooses n, or the complement of m where [condition] does not hold.
int selectComplement(int d, int n, int m, Condition condition) =>
    0xda800000 | m << 16 | condition.bits << 12 | n << 5 | d;

/// CSINC chooses n, or m plus one where [condition] does not hold.
int selectIncrement(int d, int n, int m, Condition condition) =>
    0x9a800400 | m << 16 | condition.bits << 12 | n << 5 | d;

/// One where [condition] holds, and otherwise zero.
int setIf(int d, Condition condition) =>
    0x9a800400 | zero << 16 | condition.inverse.bits << 12 | zero << 5 | d;

/// FMOV Dd, #imm encodes a sign, exponent -3..4 and four fraction
/// bits. Within that range the low three biased exponent bits already
/// have the instruction's required order. Only positive zero uses XZR.
int? immediateDouble(int d, int bits) {
  if (bits == 0) return move(d, zero);
  final exponent = (bits >>> 52) & 2047;
  if (exponent < 1020 || exponent > 1027 || bits & ((1 << 48) - 1) != 0) {
    return null;
  }
  final immediate = (bits >>> 56 & 128) | (bits >>> 48 & 127);
  return 0x1e601000 | immediate << 13 | (d - d0);
}

int move(int d, int m) => switch ((d >= d0, m >= d0)) {
  (false, false) => 0xaa0003e0 | m << 16 | d,
  (true, false) => 0x9e670000 | m << 5 | (d - d0),
  (false, true) => 0x9e660000 | (m - d0) << 5 | d,
  (true, true) => 0x1e604000 | (m - d0) << 5 | (d - d0),
};

/// SXTW Xd, Wn (SBFM Xd, Xn, #0, #31).
/// The signed number in [count] bits of [n] from bit [from] on.
int signedField(int d, int n, int from, int count) =>
    0x93400000 | from << 16 | from + count - 1 << 10 | n << 5 | d;

int signExtendWord32(int d, int n) => 0x93407c00 | n << 5 | d;

int moveWord32(int d, int m) => 0x2a0003e0 | m << 16 | d;

int moveWide(int d, int value, int shift) =>
    0xd2800000 | shift ~/ 16 << 21 | value << 5 | d;

int moveInverted(int d, int value, int shift) =>
    0x92800000 | shift ~/ 16 << 21 | value << 5 | d;

int moveKeep(int d, int value, int shift) =>
    0xf2800000 | shift ~/ 16 << 21 | value << 5 | d;

/// Loads the word at [n] plus eight times [index].
int loadWord(int t, int n, int index) => loadSized(t, n, 8, index);

int store(int t, int n, int index) => storeSized(t, n, 8, index);

/// How a pair or indexed access moves its base: not, before or after.
enum Writeback(final int pairBits) {
  none(2),
  before(3),
  after(1),
}

/// `stp` or `ldp` of two registers of one kind at [n] plus eight times
/// [index].
int pair(
  int t1,
  int t2,
  int n,
  int index, {
  required bool load,
  Writeback writeback = .none,
}) =>
    (t1 < d0 ? 0xa8000000 : 0x6c000000) |
    writeback.pairBits << 23 |
    (load ? 1 << 22 : 0) |
    (index & 0x7f) << 15 |
    (t2 & 31) << 10 |
    n << 5 |
    (t1 & 31);

/// Loads or stores the low [bytes] bytes of [t] at [n] plus [m], which counts
/// accesses where [scaled] and otherwise bytes. A load clears the rest.
int atIndex(
  int t,
  int n,
  int m,
  int bytes, {
  required bool load,
  bool scaled = false,
}) =>
    0x38206800 |
    (bytes.bitLength - 1) << 30 |
    (t >= d0 ? 1 << 26 : 0) |
    (load ? 1 << 22 : 0) |
    m << 16 |
    (scaled ? 1 << 12 : 0) |
    n << 5 |
    (t & 31);

/// `str` or `ldr` of one register that moves [n] by [bytes] before or after.
int indexed(
  int t,
  int n,
  int bytes, {
  required bool load,
  required bool before,
}) =>
    (t < d0 ? 0xf8000000 : 0xfc000000) |
    (load ? 1 << 22 : 0) |
    (bytes & 0x1ff) << 12 |
    (before ? 0xc00 : 0x400) |
    n << 5 |
    (t & 31);

/// `stp x29, x30, [sp, #-16]!`
const pushFrame = 0xa9bf7bfd;

/// `ldp x29, x30, [sp], #16`
const popFrame = 0xa8c17bfd;

const returnToLink = 0xd65f03c0;

/// `brk #1`.
const breakpoint = 0xd4200020;

/// `adr`: the address [distance] bytes ahead.
int nearAddress(int d, int distance) =>
    0x10000000 | (distance & 3) << 29 | (distance >> 2 & 0x7ffff) << 5 | d;

/// Writes x2 to the word at x0 if that is x1. Gives the old word in x0.
List<int> exchangeWord({required bool lse}) => lse
    ? [
        0xc8e1fc02, // CASAL x1, x2, [x0]
        move(0, 1),
      ]
    : [
        0xc85ffc03, // LDAXR x3, [x0]
        compareRegisters(3, 1),
        branchIf(.ne, 3),
        0xc804fc02, // STLXR w4, x2, [x0]
        branchIfZero(4, -4, ifNonzero: true),
        move(0, 3),
      ];

/// A branch, a call or a conditional branch to [distance] words ahead.
int branch(int distance) => 0x14000000 | distance & 0x3ffffff;

int call(int distance) => 0x94000000 | distance & 0x3ffffff;

int branchIf(Condition condition, int distance) =>
    0x54000000 | (distance & 0x7ffff) << 5 | condition.bits;

/// Whether the low half of what an addition or a subtraction gives comes from
/// the low halves of its registers, which it then does not shift down.
bool addsLow(int word) =>
    word & 0x1f000000 != 0x0b000000 ||
    word & 7 << 21 == 0 && (word >> 10) & 63 < 32;

/// An addition, subtraction or multiply-add on 32-bit registers, into [d].
int narrowed(int word, int d) => word & 0x7fffffe0 | d;

/// TBNZ where [set], or TBZ, with a signed 14-bit instruction offset.
int branchOnBit(int t, int bit, int distance, {required bool set}) =>
    0x36000000 |
    (bit >> 5) << 31 |
    (set ? 1 << 24 : 0) |
    (bit & 31) << 19 |
    (distance & 0x3fff) << 5 |
    t;

/// Loads the word or the double at [n] into [t] and moves [n] past it.
int loadAndAdvance(int t, int n) =>
    (t < d0 ? 0xf8408400 : 0xfc408400) | n << 5 | t & 31;

/// Loads the double [distance] words from the instruction.
int loadNear(int d, int distance) =>
    0x5c000000 | (distance & 0x7ffff) << 5 | (d - d0);

/// `cbnz`, or `cbz` where not [ifNonzero]. A [narrow] one tests the low half.
int branchIfZero(
  int t,
  int distance, {
  required bool ifNonzero,
  bool narrow = false,
}) =>
    (narrow ? 0x34000000 : 0xb4000000) |
    (ifNonzero ? 1 << 24 : 0) |
    (distance & 0x7ffff) << 5 |
    t;

/// The instructions that make [value] in register [d].
List<int> materialize(int d, int value) {
  final parts = [
    for (var shift = 0; shift < 64; shift += 16) value >> shift & 0xffff,
  ];
  final inverted =
      parts.where((part) => part == 0xffff).length >
      parts.where((part) => part == 0).length;
  final skipped = inverted ? 0xffff : 0;
  final words = <int>[];
  for (final (i, part) in parts.indexed) {
    if (part == skipped) continue;
    words.add(switch (words.isEmpty) {
      true when inverted => moveInverted(d, part ^ 0xffff, i * 16),
      true => moveWide(d, part, i * 16),
      false => moveKeep(d, part, i * 16),
    });
  }
  return words.isEmpty
      ? [inverted ? moveInverted(d, 0, 0) : moveWide(d, 0, 0)]
      : words;
}
