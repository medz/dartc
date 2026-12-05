import 'dart:typed_data';

import 'package:dartc_compiler/lir.dart';

import '../machine.dart';
import 'assembler.dart';
import 'registers.dart';

/// Emits operations whose operands and result are in registers.
abstract class Arm64Operations(@override final Arm64Assembler assembler)
    extends Machine {
  @override
  bool takesDisplacement(Width width, int offset) =>
      Arm64Assembler.reaches(width, offset);

  /// Computes [instruction] into [d]; [d] may equal any operand.
  @override
  void operation(
    LirInstruction instruction,
    int d,
    List<int> operands, {
    int? immediate,
    int? displacement,
    bool isScaled = false,
  }) {
    switch (instruction) {
      case ConstInt(:final value):
        assembler.constant(d, value);
      case ConstFloat(:final value):
        final bits = ByteData(8)..setFloat64(0, value);
        assembler
          ..constant(leftScratch, bits.getInt64(0))
          ..bitsToFloat(d, leftScratch);
      case SymbolAddress(:final symbol) || StaticObject(:final symbol):
        assembler.address(d, symbol);
      case IntBinary(:final op) when immediate != null:
        _immediate(op, d, operands.single, immediate);
      case IntBinary(:final op):
        _integer(op, d, operands[0], operands[1]);
      case final Packed vector:
        assembler.packed(vector, operands, leftFloatScratch, rightFloatScratch);
      case FloatBinary(:final op):
        _float(op, d, operands[0], operands[1]);
      case TrailingZeros():
        assembler.trailingZeros(d, operands[0]);
      case FloatUnary(op: .neg):
        assembler.fneg(d, operands[0]);
      case FloatUnary(op: .sqrt):
        assembler.fsqrt(d, operands[0]);
      case Convert(:final op):
        _convert(op, d, operands[0]);
      case PtrAdd():
        assembler.add(d, operands[0], operands[1]);
      case Load():
        _load(
          instruction,
          d,
          operands,
          displacement ?? instruction.offset,
          isScaled: isScaled,
        );
      case FrameAddress():
        assembler.mov(d, Arm64Assembler.frame);
      case ConstNull():
        assembler.constant(d, 0);
      case Compare():
        assembler.cset(d, compare(instruction, operands, immediate));
      case Store() || LirCall() || Resume():
        throw StateError('Unchecked instruction: $instruction');
    }
  }

  /// Compares [operands], of which the right one can be [immediate], and gives
  /// the condition for what [comparison] asks.
  Condition compare(Compare comparison, List<int> operands, int? immediate) {
    if (comparison.left.type == .f64) {
      assembler.fcmp(operands[0], operands[1]);
      return _floatCondition(comparison.relation);
    }
    immediate == null
        ? assembler.cmp(operands[0], operands[1])
        : assembler.cmpImmediate(operands[0], immediate);
    return _condition(comparison.relation);
  }

  /// d = l op [value], which the instruction can have.
  void _immediate(IntOp op, int d, int l, int value) {
    switch (op) {
      case .add:
        assembler.addSigned(d, l, value);
      case .sub:
        assembler.addSigned(d, l, -value);
      case .mul:
        assembler.lslImmediate(d, l, value.bitLength - 1);
      case .and:
        assembler.andMask(d, l, Arm64Assembler.maskOf(value)!);
      case .or:
        assembler.orrMask(d, l, Arm64Assembler.maskOf(value)!);
      case .xor:
        assembler.eorMask(d, l, Arm64Assembler.maskOf(value)!);
      case .shl:
        assembler.lslImmediate(d, l, value);
      case .sar:
        assembler.asrImmediate(d, l, value);
      case .shr:
        assembler.lsrImmediate(d, l, value);
      case .div || .rem:
        throw StateError('${op.name} has no immediate.');
    }
  }

  void _load(
    Load load,
    int d,
    List<int> operands,
    int displacement, {
    required bool isScaled,
  }) {
    final index = load.index == null ? null : operands[1];
    if (index != null && displacement == 0) {
      assembler.loadWidthAt(
        load.width,
        d,
        operands[0],
        index,
        isScaled: isScaled,
      );
      return;
    }
    final (base, offset) = _address(
      load.width,
      operands[0],
      index,
      displacement,
      isScaled: isScaled,
    );
    assembler.loadWidth(load.width, d, base, offset);
  }

  /// Stores register [value] at [base] plus the register [index], if any.
  ///
  /// [value] is neither of the scratch registers used for addresses.
  @override
  void store(
    Store store,
    int base,
    int? index,
    int value, {
    bool isScaled = false,
  }) {
    final (at, offset) = _address(
      store.width,
      base,
      index,
      store.offset,
      isScaled: isScaled,
    );
    assembler.storeWidth(
      store.width,
      value,
      at,
      offset,
      scratch: rightFloatScratch,
    );
  }

  /// A base register and offset that one instruction can encode.
  ///
  /// Only the second word scratch and the far scratch are changed.
  (int, int) _address(
    Width width,
    int base,
    int? index,
    int offset, {
    required bool isScaled,
  }) {
    if (index != null) {
      isScaled
          ? assembler.addScaled(farScratch, base, index, width.shift)
          : assembler.add(farScratch, base, index);
      base = farScratch;
    }
    if (Arm64Assembler.reaches(width, offset)) return (base, offset);
    assembler
      ..constant(rightScratch, offset)
      ..add(farScratch, base, rightScratch);
    return (farScratch, 0);
  }

  void _integer(IntOp op, int d, int l, int r) {
    switch (op) {
      case .add:
        assembler.add(d, l, r);
      case .sub:
        assembler.sub(d, l, r);
      case .mul:
        assembler.mul(d, l, r);
      case .div:
        assembler.sdiv(d, l, r);
      case .rem:
        assembler
          ..sdiv(farScratch, l, r)
          ..msub(d, farScratch, r, l);
      case .and:
        assembler.and(d, l, r);
      case .or:
        assembler.orr(d, l, r);
      case .xor:
        assembler.eor(d, l, r);
      case .shl:
        assembler.lsl(d, l, r);
      case .sar:
        assembler.asr(d, l, r);
      case .shr:
        assembler.lsr(d, l, r);
    }
  }

  void _float(FloatOp op, int d, int l, int r) {
    switch (op) {
      case .add:
        assembler.fadd(d, l, r);
      case .sub:
        assembler.fsub(d, l, r);
      case .mul:
        assembler.fmul(d, l, r);
      case .div:
        assembler.fdiv(d, l, r);
    }
  }

  void _convert(Conversion op, int d, int n) {
    switch (op) {
      case .intToFloat:
        assembler.intToFloat(d, n);
      case .floatToInt:
        assembler.floatToInt(d, n);
      case .intBitsToFloat:
        assembler.bitsToFloat(d, n);
      case .floatBitsToInt:
        assembler.floatToBits(d, n);
      case .intToPtr || .ptrToInt || .intToRef || .refToInt:
        // Integers, addresses and references share one form.
        if (d != n) assembler.mov(d, n);
    }
  }

  static Condition _condition(Relation relation) => switch (relation) {
    .eq => .eq,
    .ne => .ne,
    .lt => .lt,
    .le => .le,
    .gt => .gt,
    .ge => .ge,
    .ult => .lo,
    .ule => .ls,
    .ugt => .hi,
    .uge => .hs,
  };

  /// Conditions that are false, or true for `ne`, when an operand is NaN.
  static Condition _floatCondition(Relation relation) => switch (relation) {
    .eq => .eq,
    .ne => .ne,
    .lt => .mi,
    .le => .ls,
    .gt => .gt,
    .ge => .ge,
    _ => throw StateError('Unchecked float comparison: $relation'),
  };
}
