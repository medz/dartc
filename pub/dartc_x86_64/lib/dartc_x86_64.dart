/// Writes x86-64 instructions, and emits functions in LIR as machine code.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_isa/allocation.dart';
import 'package:dartc_isa/dartc_isa.dart';
import 'package:dartc_isa/moves.dart' hide left, right;
import 'package:dartc_isa/moves.dart' as moves show left, right;
import 'package:dartc_object/dartc_object.dart';

part 'src/bits.dart';
part 'src/words.dart';
part 'src/calls.dart';
part 'src/branches.dart';
part 'src/emitter.dart';
part 'src/frames.dart';
part 'src/isa.dart';
part 'src/lanes.dart';
part 'src/locks.dart';
part 'src/opcodes.dart';
part 'src/products.dart';
part 'src/registers.dart';
part 'src/slots.dart';
part 'src/vectors.dart';
part 'src/widths.dart';

const x64StubBytes = 8;

/// Jumps to [count] imports through consecutive slots, from [address] on.
Uint8List x64Stubs(int count, int address, int slots) {
  final code = ByteData(count * x64StubBytes);
  for (var i = 0; i < count; i++) {
    final at = i * x64StubBytes;
    code
      ..setUint16(at, 0x25ff, .little) // jmp [rip + ..]
      ..setInt32(at + 2, slots + i * 8 - (address + at + 6), .little)
      ..setUint16(at + 6, 0x9090); // nop
  }
  return code.buffer.asUint8List();
}

const _doubles = 'dartc.double.';

/// The bytes behind [symbol] if code refers to a double by it.
Uint8List? doubleConstant(String symbol) {
  if (!symbol.startsWith(_doubles)) return null;
  final words = [
    for (final at in [8, 0])
      int.parse(
        symbol.substring(_doubles.length + at).substring(0, 8),
        radix: 16,
      ),
  ];
  return Uint8List.sublistView(Uint32List.fromList(words));
}

/// A base plus a scaled index and signed byte displacement, or a symbol
/// relative to the end of the instruction.
final class const Memory._(
  final int base,
  final int offset,
  final int? index,
  final int shift,
  final String? _symbol,
) {
  const new(int base, {int offset = 0, int? index, int shift = 0})
    : this._(base, offset, index, shift, null);

  const new relative(String symbol, [int offset = 0])
    : this._(0, offset, null, 0, symbol);
}

/// x86-64 instructions with register numbers 0 to 15 in each bank.
/// Local branch widths are chosen when all labels are bound.
final class X64Assembler({final X64Abi abi = .systemV}) extends Assembler {
  static const rax = 0, rcx = 1, rdx = 2, rbx = 3, rsp = 4, rbp = 5;
  static const rsi = 6, rdi = 7, r8 = 8, r9 = 9, r10 = 10, r11 = 11;

  final _bytes = CodePages();
  final _refs = <Relocation>[];
  final _branches = <_Branch>[];

  @override
  int get offset => _bytes.length;

  @override
  Assembly finish([Map<String, int> symbols = const {}]) {
    final layout = _Layout(_branches);
    final code = layout.encode(_bytes, _branches);
    if (layout.growth == 0) {
      return Assembly(TextSection.take(code, symbols, _refs, safepoints));
    }
    final at = layout.offset;
    return Assembly(
      TextSection.take(
        code,
        {for (final entry in symbols.entries) entry.key: at(entry.value)},
        [
          for (final r in _refs)
            Relocation(at(r.offset), r.kind, r.symbol, r.addend),
        ],
        [for (final p in safepoints) p.at(at(p.offset))],
      ),
      finalOffset: at,
    );
  }

  void _byte(int value) => _bytes.byte(value);

  void _int32(int value) {
    _byte(value);
    _byte(value >> 8);
    _byte(value >> 16);
    _byte(value >> 24);
  }

  void _symbol(RelocationKind kind, String symbol, [int addend = 0]) {
    _refs.add(Relocation(offset, kind, symbol, addend));
    _int32(0);
  }

  /// REX also selects SPL through DIL in place of the high byte registers.
  void _opcode(
    int opcode,
    int reg,
    int rm, {
    int index = 0,
    bool wide = true,
    bool byte = false,
  }) {
    if (opcode > 0xffff) _byte(opcode >> 16);
    final rex =
        (wide ? 8 : 0) | ((reg >> 3) << 2) | ((index >> 3) << 1) | (rm >> 3);
    if (rex != 0 || byte) _byte(0x40 | rex);
    if (opcode & 0xff00 != 0) _byte(opcode >> 8);
    _byte(opcode);
  }

  void _reg(
    int opcode,
    int reg,
    int rm, {
    bool wide = true,
    bool byte = false,
  }) {
    _opcode(opcode, reg, rm, wide: wide, byte: byte);
    _byte(0xc0 | (reg & 7) << 3 | rm & 7);
  }

  /// Every memory instruction ends in a ModR/M byte, optional SIB and
  /// displacement. RBP and R13 require an explicit displacement of zero.
  void _memory(
    int opcode,
    int reg,
    Memory address, {
    bool wide = true,
    bool byte = false,
    int trailing = 0,
  }) {
    _opcode(
      opcode,
      reg,
      address.base,
      index: address.index ?? 0,
      wide: wide,
      byte: byte && reg >= 4,
    );
    _address(reg, address, trailing);
  }

  void _address(int reg, Memory address, [int trailing = 0]) {
    final Memory(:base, :index, :shift, :offset) = address;
    final field = (reg & 7) << 3;
    if (address._symbol case final symbol?) {
      _byte(field | 5);
      // RIP names the end of the instruction, including any immediate.
      _symbol(.relative32, symbol, offset - trailing);
      return;
    }
    if (!isImmediate(offset)) throw RangeError.value(offset, 'offset');
    final mode = offset.bitLength >= 8
        ? 2
        : offset != 0 || base & 7 == rbp
        ? 1
        : 0;
    final sib = index != null || base & 7 == rsp;
    _byte(mode << 6 | field | (sib ? 4 : base & 7));
    if (sib) {
      if (index == rsp) throw ArgumentError.value(index, 'index');
      if (shift < 0 || shift > 3) throw RangeError.value(shift, 'shift');
      _byte(shift << 6 | ((index ?? rsp) & 7) << 3 | base & 7);
    }
    if (mode == 1) _byte(offset);
    if (mode == 2) _int32(offset);
  }

  static bool isImmediate(int value) => value.bitLength < 32;

  int _literal = 0, _literalIn = 0, _literalEnd = -1;

  /// Whether register [d] still holds the [value] that [constant] wrote.
  bool _holds(int d, int value) =>
      _literalEnd == offset && _literalIn == d && _literal == value;

  final _copies = Copies();
  static int _inFrame(Memory at) => at.offset - 1 << 32;

  /// The instruction since [before] wrote only the place [d], if any.
  void _keep(int before, [int? d]) {
    if (_literalEnd == before && _literalIn != d) _literalEnd = offset;
    _copies.wrote(before, offset, d);
  }

  /// Other ways lead to a label, so nothing stays known there.
  @override
  void bind(CodeLabel label) {
    super.bind(label);
    _literalEnd = -1;
    _copies.forget();
  }

  /// Writes register [s] to a word of the frame that no address names.
  void spill(int s, Memory at) {
    final to = _inFrame(at), before = offset;
    if (_copies.areSame(before, to, s)) return;
    _memory(0x89, s, at);
    _copies.copied(before, offset, to, s);
  }

  /// A register that has the word at [at], which [spill] wrote or [fill] read.
  int? registerWith(Memory at) => _copies.registerWith(offset, _inFrame(at));

  void fill(int d, Memory at, {bool narrow = false}) {
    final from = _inFrame(at), before = offset;
    if (_copies.areSame(before, d, from)) return;
    if (_copies.registerWith(before, from) case final r?) return mov(d, r);
    _memory(0x8b, d, at, wide: !narrow);
    _copies.copied(before, offset, d, from);
  }

  @override
  void constant(int d, int value) {
    final before = offset;
    final zeroExtend = value >= 0 && value < 1 << 32;
    if (!zeroExtend && isImmediate(value)) {
      _reg(0xc7, 0, d);
      _int32(value);
      return _keep(before, d);
    }
    _opcode(0xb8 | d & 7, 0, d, wide: !zeroExtend);
    _int32(value);
    if (!zeroExtend) _int32(value >> 32);
    _keep(before, d);
    _literal = value;
    _literalIn = d;
    _literalEnd = offset;
  }

  void mov(int d, int m, {bool narrow = false}) {
    final before = offset;
    if (!narrow && _copies.areSame(before, d, m)) return;
    _reg(0x89, m, d, wide: !narrow);
    _keep(before, d);
    if (!narrow && d != m) _copies.copied(offset, offset, d, m);
  }

  void extend32(int d, int m, {required bool signed}) {
    final before = offset;
    signed ? _reg(0x63, d, m) : _reg(0x8b, d, m, wide: false);
    _keep(before, d);
  }

  void swapBytes(int d, {required bool narrow}) =>
      _opcode(0x0fc8 | d & 7, 0, d, wide: !narrow);
  void moveIf(X64Condition condition, int d, int m, {bool narrow = false}) =>
      _reg(0x0f40 | condition.bits, d, m, wide: !narrow);
  void binary(Alu op, int d, int m, {bool narrow = false}) {
    final before = offset;
    _reg(op.bits << 3 | 1, m, d, wide: !narrow);
    _keep(before, d);
  }

  void binaryAt(Alu op, Memory at, int m, {bool narrow = false}) =>
      _memory(op.bits << 3 | 1, m, at, wide: !narrow);
  void binaryFrom(Alu op, int d, Memory at, {bool narrow = false}) =>
      _memory(op.bits << 3 | 3, d, at, wide: !narrow);
  void binaryImmediate(Alu op, int d, int value, {bool narrow = false}) {
    if (!isImmediate(value)) throw RangeError.value(value);
    final at = offset;
    final short = value.bitLength < 8;
    // A nonnegative sign-extended mask already clears the high word.
    // A 32-bit AND has the same result and sign and zero flags. The caller
    // knows a [narrow] word to have a high half of zeros.
    final wide = !narrow && (op != .and || value < 0);
    if (d == rax && !short) {
      // The accumulator has its own imm32 opcode, without a ModR/M.
      _opcode(op.bits << 3 | 5, 0, 0, wide: wide);
    } else {
      _reg(short ? 0x83 : 0x81, op.bits, d, wide: wide);
    }
    short ? _byte(value) : _int32(value);
    _keep(at, op == .cmp ? null : d);
  }

  void shiftByCl(Shift op, int d) => _reg(0xd3, op.bits, d);
  void shiftImmediate(Shift op, int d, int count, {bool narrow = false}) {
    final before = offset;
    _reg(count == 1 ? 0xd1 : 0xc1, op.bits, d, wide: !narrow);
    if (count != 1) _byte(count);
    _keep(before, d);
  }

  void setCarry() => _byte(0xf9);
  void testBit(int m, int index) => _reg(0x0fa3, index, m);
  void setBit(int d, int index) => _reg(0x0fab, index, d);
  void turnBit(int d, int index) => _reg(0x0fbb, index, d);
  void neg(int d, {bool narrow = false}) => _reg(0xf7, 3, d, wide: !narrow);
  void complement(int d, {bool narrow = false}) =>
      _reg(0xf7, 2, d, wide: !narrow);
  void multiplyUnsigned(int m) => _reg(0xf7, 4, m);
  void divideUnsigned(int m, {bool narrow = false}) =>
      _reg(0xf7, 6, m, wide: !narrow);

  /// Divides the word in rax, whose sign fills rdx.
  void divideSigned(int m) {
    _byte(0x48);
    _byte(0x99); // CQO
    _reg(0xf7, 7, m);
  }

  void imul(int d, int m, {bool narrow = false}) =>
      _reg(0x0faf, d, m, wide: !narrow);
  void multiplyAt(int d, Memory m, {bool narrow = false}) =>
      _memory(0x0faf, d, m, wide: !narrow);
  void imulImmediate(int d, int m, int value, {bool narrow = false}) {
    if (!isImmediate(value)) throw RangeError.value(value);
    final before = offset;
    final short = value.bitLength < 8;
    _reg(short ? 0x6b : 0x69, d, m, wide: !narrow);
    short ? _byte(value) : _int32(value);
    _keep(before, d);
  }

  // Both scans set ZF on zero with an undefined destination. After BSR
  // inverting the low six bits maps bit indices to counts and 127 to 64.
  // A proven nonzero input needs no fallback register.
  void _countZeros(int d, int m, int? scratch, {required bool trailing}) {
    // Older processors read TZCNT as BSF, equal for every nonzero word.
    if (trailing && scratch == null) return tzcnt(d, m);
    if (scratch != null) constant(scratch, trailing ? 64 : 127);
    _reg(trailing ? 0x0fbc : 0x0fbd, d, m);
    if (scratch != null) moveIf(.equal, d, scratch);
    if (!trailing) binaryImmediate(.xor, d, 63);
  }

  void tzcnt(int d, int m) => _reg(0xf30fbc, d, m);
  void test(int n, int m, {bool narrow = false}) {
    final before = offset;
    _reg(0x85, m, n, wide: !narrow);
    _keep(before);
  }

  void testByteImmediate(int n, int mask) {
    _reg(0xf6, 0, n, wide: false, byte: n >= 4);
    _byte(mask);
  }

  void setByte(int d, X64Condition condition) =>
      _reg(0x0f90 | condition.bits, 0, d, wide: false, byte: d >= 4);
  void extendByte(int d, int m) =>
      _reg(0x0fb6, d, m, wide: false, byte: m >= 4);

  void lea(int d, Memory at, {bool narrow = false}) {
    if (at case Memory(_symbol: null, :final base, index: null, offset: 0)) {
      return mov(d, base, narrow: narrow);
    }
    final before = offset;
    _memory(0x8d, d, at, wide: !narrow);
    _keep(before, d);
  }

  void compare(int n, Memory at) {
    final before = offset;
    _memory(0x3b, n, at);
    _keep(before);
  }

  void _compareToZero(Memory at, {required bool byte}) {
    final before = offset;
    _memory(byte ? 0x80 : 0x83, 7, at, wide: false, trailing: 1);
    _byte(0);
    _keep(before);
  }

  void _compareToWord(Memory at, int value, {bool narrow = true}) {
    final before = offset;
    _immediateAt(.cmp, at, value, narrow: narrow);
    _keep(before);
  }

  void _immediateAt(Alu op, Memory at, int value, {required bool narrow}) {
    final short = value.bitLength < 8, trailing = short ? 1 : 4;
    final opcode = short ? 0x83 : 0x81;
    _memory(opcode, op.bits, at, wide: !narrow, trailing: trailing);
    short ? _byte(value) : _int32(value);
  }

  void binaryImmediateAt(Alu op, Memory at, int value, {bool narrow = false}) {
    if (!isImmediate(value)) throw RangeError.value(value);
    // INC and DEC take no immediate.
    final step = switch (op) {
      .add => value,
      .sub => -value,
      _ => 0,
    };
    if (step == 1 || step == -1) {
      return _memory(0xff, step > 0 ? 0 : 1, at, wide: !narrow);
    }
    _immediateAt(op, at, value, narrow: narrow);
  }

  /// Loads what tells threads apart from FS:[0], or on Windows the address of
  /// the TEB from GS:[0x30]. A SIB with neither base nor index addresses it
  /// by its displacement within the segment.
  void threadPointer(int d) {
    _byte(abi == .windows ? 0x65 : 0x64);
    _opcode(0x8b, d, 0);
    _byte((d & 7) << 3 | 4);
    _byte(0x25);
    _int32(abi == .windows ? 0x30 : 0);
  }

  void load(int d, Memory at, {bool float = false}) {
    final before = offset;
    _memory(float ? 0xf20f10 : 0x8b, d, at, wide: !float);
    _keep(before, float ? null : d);
  }

  void store(int s, Memory at, {bool float = false}) {
    final before = offset;
    _memory(float ? 0xf20f11 : 0x89, s, at, wide: !float);
    _keep(before, _inFrame(at));
  }

  void loadWidth(AccessWidth width, int d, Memory at) {
    final before = offset;
    switch (width) {
      case .byte:
        _memory(0x0fb6, d, at, wide: false);
      case .half:
        _memory(0x0fb7, d, at, wide: false);
      case .word32:
        _memory(0x8b, d, at, wide: false);
      case .word:
        load(d, at);
    }
    _keep(before, d);
  }

  void loadSigned(int d, Memory at) {
    final before = offset;
    _memory(0x63, d, at);
    _keep(before, d);
  }

  // A 64-bit store sign extends imm32.
  void _storeImmediate(AccessWidth width, int value, Memory at) {
    final before = offset;
    if (width == .byte) {
      _memory(0xc6, 0, at, wide: false, trailing: 1);
      _byte(value);
    } else if (width == .half) {
      _memory(0x6600c7, 0, at, wide: false, trailing: 2);
      _byte(value & 0xff);
      _byte(value >> 8 & 0xff);
    } else {
      _memory(0xc7, 0, at, wide: width == .word, trailing: 4);
      _int32(value);
    }
    _keep(before, _inFrame(at));
  }

  void storeWidth(AccessWidth width, int s, Memory at) {
    final before = offset;
    switch (width) {
      case .byte:
        _memory(0x88, s, at, wide: false, byte: true);
      case .half:
        _memory(0x660089, s, at, wide: false);
      case .word32:
        _memory(0x89, s, at, wide: false);
      case .word:
        store(s, at);
    }
    _keep(before, _inFrame(at));
  }

  void loadVector(int d, Memory at) => _memory(0x0f10, d, at, wide: false);
  void storeVector(int s, Memory at) => _memory(0x0f11, s, at, wide: false);
  void sse(Sse op, int d, int m) {
    _reg(op.opcode, d, m, wide: false);
    if (op.predicate case final predicate?) _byte(predicate);
  }

  /// Shifts each lane of [bytes].
  void shiftVector(int d, LaneShift shift, int bits, {required int bytes}) {
    final operation = switch (shift) {
      .left => 6,
      .right => 2,
      .rightSigned => 4,
    };
    _reg(0x660f71 + bytes ~/ 4, operation, d, wide: false);
    _byte(bits);
  }

  /// Moves all bytes down by [count] and fills with zeroes.
  void dropBytes(int d, int count) {
    _reg(0x660f73, 3, d, wide: false); // PSRLDQ
    _byte(count);
  }

  void sseAt(Sse op, int d, Memory m) => _memory(op.opcode, d, m, wide: false);

  void intToFloat(int d, int m) => _reg(0xf20f2a, d, m);
  void floatToInt(int d, int m) => _reg(0xf20f2c, d, m);
  void bitsToFloat(int d, int m) => _reg(0x660f6e, d, m);
  void floatToBits(int d, int m) => _reg(0x660f7e, m, d);

  void push(int n) => _opcode(0x50 | n & 7, 0, n, wide: false);
  void pop(int n) => _opcode(0x58 | n & 7, 0, n, wide: false);
  void leave() => _byte(0xc9);
  void ret() => _byte(0xc3);

  @override
  void breakpoint() => _byte(0xcc);
  void syscall() {
    _byte(0x0f);
    _byte(0x05);
  }

  /// CMPXCHG compares EAX with the word at [address]. XCHG needs no LOCK.
  void compareExchange32(Memory address, int replacement) {
    _byte(0xf0);
    _memory(0x0fb1, replacement, address, wide: false);
  }

  void exchange(Memory address, int value) =>
      _memory(0x87, value, address, wide: false);

  /// LOCK DEC leaves ZF set when the word reaches zero.
  void decrement32(Memory address) {
    _byte(0xf0);
    _memory(0xff, 1, address, wide: false);
  }

  /// LOCK XADD adds [value] to the word at [address] and leaves the word it
  /// found in [value].
  void exchangeAdd32(Memory address, int value) {
    _byte(0xf0);
    _memory(0x0fc1, value, address, wide: false);
  }

  void lea32(int d, Memory at) => _memory(0x8d, d, at, wide: false);

  void call(String symbol) {
    _byte(0xe8);
    _symbol(.call32, symbol);
  }

  void tailCall(String symbol) {
    _byte(0xe9);
    _symbol(.call32, symbol);
  }

  void callRegister(int n) => _reg(0xff, 2, n, wide: false);
  void jumpRegister(int n) => _reg(0xff, 4, n, wide: false);
  void callLabel(CodeLabel label) => _branch(0xe8, label);

  /// Marks the call before with its [handler], as [x64CatchMark] tells.
  void catchAt(CodeLabel handler) {
    _byte(0x0f);
    _byte(0x1f);
    _branch(0x05, handler);
  }

  @override
  void jump(CodeLabel label) {
    _branch(0xeb, label);
  }

  void jumpIf(X64Condition condition, CodeLabel label, {bool holds = true}) {
    final at = offset;
    _branch(0x70 | condition.bits ^ (holds ? 0 : 1), label);
    _keep(at);
  }

  void _branch(int opcode, CodeLabel label) {
    _branches.add(_Branch(offset, opcode, label));
    _byte(opcode);
    _branches.last.fixed ? _int32(0) : _byte(0);
  }
}
