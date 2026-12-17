import 'dart:typed_data';

import 'package:dartc_compiler/lir.dart';

import '../code.dart';
import '../machine.dart';
import 'registers.dart';

/// Emits operations whose operands and result are in registers.
abstract class Arm64Operations(@override final Arm64Assembler assembler)
    extends Machine {
  @override
  bool takesDisplacement(Width width, int offset) =>
      Arm64Assembler.reaches(width.access, offset);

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
        address(d, symbol);
      case IntBinary(:final op) when immediate != null:
        _immediate(op, d, operands.single, immediate);
      case IntBinary(:final op):
        _integer(op, d, operands[0], operands[1]);
      case final Packed vector:
        _packed(vector, operands);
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

  void address(int d, String symbol) {
    if (isolated[symbol] case final at?) {
      if (Arm64Assembler.isAddable(at)) {
        assembler.addSigned(d, registers.isolate, at);
      } else {
        assembler
          ..constant(d, at)
          ..add(d, registers.isolate, d);
      }
    } else {
      assembler.address(d, symbol);
    }
  }

  void _packed(Packed vector, List<int> operands) {
    final [result, left, right] = operands;
    const a = leftFloatScratch, b = rightFloatScratch;
    void access(int t, int base, {bool load = true}) {
      var offset = vector.offset;
      if (!Arm64Assembler.vectorReaches(offset)) {
        assembler
          ..constant(farScratch, offset)
          ..add(farScratch, base, farScratch);
        base = farScratch;
        offset = 0;
      }
      assembler.vector(t, base, offset, load: load);
    }

    access(a, left);
    final op = vector.op;
    if (!op.unary) access(b, right);
    if (op.shift) {
      assembler.neon(.dup4s, b, b);
      if (op != .shlI32) assembler.neon(.neg4s, b, b);
    }
    final Neon instruction = switch (op) {
      .addF32 => .fadd4s,
      .subF32 => .fsub4s,
      .mulF32 => .fmul4s,
      .divF32 => .fdiv4s,
      .addF64 => .fadd2d,
      .subF64 => .fsub2d,
      .mulF64 => .fmul2d,
      .divF64 => .fdiv2d,
      .sqrtF32 => .fsqrt4s,
      .sqrtF64 => .fsqrt2d,
      .addI32 => .add4s,
      .subI32 => .sub4s,
      .andI32 => .and,
      .orI32 => .orr,
      .xorI32 => .eor,
      .eqF32 || .neF32 => .fcmeq4s,
      .ltF32 || .minF32 || .maxF32 => .fcmgt4s,
      .leF32 => .fcmge4s,
      .minF64 || .maxF64 => .fcmgt2d,
      .eqI32 => .cmeq4s,
      .gtI32 => .cmgt4s,
      .shlI32 || .sarI32 => .sshl4s,
      .shrI32 => .ushl4s,
    };
    if (op.unary) {
      assembler.neon(instruction, a, a);
    } else if (op == .ltF32 || op == .leF32 || op == .minF32 || op == .minF64) {
      assembler.neon(instruction, a, b, a);
    } else {
      assembler.neon(instruction, a, a, b);
    }
    if (op.minMax) {
      // Select the right operand for equal or unordered lanes.
      assembler
        ..neon(.bic, b, b, a)
        ..pushQ(b);
      access(b, left);
      assembler
        ..neon(.and, a, a, b)
        ..popQ(b)
        ..neon(.orr, a, a, b);
    }
    if (op == .neF32) assembler.neon(.mvn, a, a);
    access(a, result, load: false);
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
        assembler.andImmediate(d, l, value);
      case .or:
        assembler.orrImmediate(d, l, value);
      case .xor:
        assembler.eorImmediate(d, l, value);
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
        load.width.access,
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
    assembler.loadWidth(load.width.access, d, base, offset);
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
      store.width.access,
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
    if (Arm64Assembler.reaches(width.access, offset)) return (base, offset);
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
