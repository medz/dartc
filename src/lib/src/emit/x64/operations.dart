import 'dart:typed_data';

import 'package:dartc_compiler/lir.dart';

import '../code.dart';
import '../machine.dart';
import 'registers.dart';

const _rax = X64Assembler.rax, _rcx = X64Assembler.rcx;
const _rdx = X64Assembler.rdx;

/// Emits operations whose operands and result are in registers.
///
/// They may change rax and, once they have read operands from there, the other
/// scratch registers.
abstract class X64Operations(@override final X64Assembler assembler)
    extends Machine {
  @override
  bool takesDisplacement(Width width, int offset) =>
      X64Assembler.isImmediate(offset);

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
          ..constant(_rax, bits.getInt64(0))
          ..bitsToFloat(d, _rax);
      case SymbolAddress(:final symbol) || StaticObject(:final symbol):
        assembler.lea(d, addressOf(symbol));
      case IntBinary(:final op) when immediate != null:
        _immediate(op, d, operands.single, immediate);
      case IntBinary(:final op):
        _integer(op, d, operands[0], operands[1]);
      case final Packed vector:
        _packed(vector, operands);
      case FloatBinary(:final op):
        _float(op, d, operands[0], operands[1]);
      case TrailingZeros():
        assembler.tzcnt(d, operands[0]);
      case FloatUnary(op: .neg):
        _negate(d, operands[0]);
      case FloatUnary(op: .sqrt):
        assembler.sse(.sqrtsd, d, operands[0]);
      case Compare(left: LirValue(type: .i64 || .ref), :final relation)
          when immediate != null:
        assembler
          ..binaryImmediate(.cmp, operands.single, immediate)
          ..setByte(_rax, _condition(relation))
          ..extendByte(d, _rax);
      case Compare(left: LirValue(type: .f64), :final relation):
        _compareFloats(relation, d, operands[0], operands[1]);
      case Compare(:final relation):
        assembler
          ..binary(.cmp, operands[0], operands[1])
          ..setByte(_rax, _condition(relation))
          ..extendByte(d, _rax);
      case Convert(:final op):
        _convert(op, d, operands[0]);
      case PtrAdd():
        assembler.lea(d, Memory(operands[0], index: operands[1]));
      case Load(:final width, :final offset, :final index):
        final at = Memory(
          operands[0],
          offset: displacement ?? offset,
          index: index == null ? null : operands[1],
          shift: isScaled ? width.shift : 0,
        );
        assembler.loadWidth(width.access, d, at);
      case FrameAddress():
        assembler.mov(d, X64Assembler.rbp);
      case ConstNull():
        assembler.constant(d, 0);
      case Store() || LirCall() || Resume():
        throw StateError('Unchecked instruction: $instruction');
    }
  }

  Memory addressOf(String symbol) => switch (isolated[symbol]) {
    final offset? => Memory.displaced(registers.isolate, offset),
    null => Memory.relative(symbol),
  };

  void _packed(Packed vector, List<int> operands) {
    final [result, left, right] = operands;
    const a = leftFloatScratch, b = rightFloatScratch;
    Memory at(int base) => Memory(base, offset: vector.offset);
    assembler.loadVector(a, at(left));
    if (!vector.op.unary) assembler.loadVector(b, at(right));
    final Sse op = switch (vector.op) {
      .addF32 => .addps,
      .subF32 => .subps,
      .mulF32 => .mulps,
      .divF32 => .divps,
      .sqrtF32 => .sqrtps,
      .minF32 => .minps,
      .maxF32 => .maxps,
      .addF64 => .addpd,
      .subF64 => .subpd,
      .mulF64 => .mulpd,
      .divF64 => .divpd,
      .sqrtF64 => .sqrtpd,
      .minF64 => .minpd,
      .maxF64 => .maxpd,
      .eqF32 => .cmpeqps,
      .neF32 => .cmpneqps,
      .ltF32 => .cmpltps,
      .leF32 => .cmpleps,
      .addI32 => .paddd,
      .subI32 => .psubd,
      .andI32 => .pand,
      .orI32 => .por,
      .xorI32 => .pxor,
      .eqI32 => .pcmpeqd,
      .gtI32 => .pcmpgtd,
      .shlI32 => .pslld,
      .sarI32 => .psrad,
      .shrI32 => .psrld,
    };
    assembler
      ..sse(op, a, vector.op.unary ? a : b)
      ..storeVector(a, at(result));
  }

  /// Stores register [value] at [base] plus the register [index], if any.
  @override
  void store(
    Store store,
    int base,
    int? index,
    int value, {
    bool isScaled = false,
  }) => assembler.storeWidth(
    store.width.access,
    value,
    Memory(
      base,
      offset: store.offset,
      index: index,
      shift: isScaled ? store.width.shift : 0,
    ),
    scratch: rightFloatScratch,
  );

  /// d = l op [value], which the instruction can have.
  void _immediate(IntOp op, int d, int l, int value) {
    switch (op) {
      case .add:
        assembler.lea(d, Memory(l, offset: value));
      case .sub:
        assembler.lea(d, Memory(l, offset: -value));
      case .mul:
        assembler.imulImmediate(d, l, value);
      case .and:
        _copy(d, l);
        assembler.binaryImmediate(.and, d, value);
      case .or:
        _copy(d, l);
        assembler.binaryImmediate(.or, d, value);
      case .xor:
        _copy(d, l);
        assembler.binaryImmediate(.xor, d, value);
      case .shl:
        _copy(d, l);
        assembler.shiftImmediate(.shl, d, value);
      case .sar:
        _copy(d, l);
        assembler.shiftImmediate(.sar, d, value);
      case .shr:
        _copy(d, l);
        assembler.shiftImmediate(.shr, d, value);
      case .div || .rem:
        throw StateError('${op.name} has no immediate.');
    }
  }

  @override
  void jumpIf(
    Compare comparison,
    List<int> operands,
    CodeLabel label, {
    required bool holds,
    int? immediate,
  }) {
    final relation = comparison.relation;
    if (comparison.left.type != .f64) {
      immediate == null
          ? assembler.binary(.cmp, operands[0], operands[1])
          : assembler.binaryImmediate(.cmp, operands[0], immediate);
      assembler.jumpIf(_condition(relation), label, holds: holds);
      return;
    }
    final [l, r] = operands;
    switch (relation) {
      case .lt || .le:
        assembler
          ..sse(.ucomisd, r, l)
          ..jumpIf(
            relation == .lt ? .above : .aboveOrEqual,
            label,
            holds: holds,
          );
      case .gt || .ge:
        assembler
          ..sse(.ucomisd, l, r)
          ..jumpIf(
            relation == .gt ? .above : .aboveOrEqual,
            label,
            holds: holds,
          );
      default:
        assembler.sse(.ucomisd, l, r);
        if ((relation == .eq) == holds) {
          // Equal, and none of them is NaN.
          final skip = CodeLabel();
          assembler
            ..jumpIf(.parity, skip)
            ..jumpIf(.equal, label)
            ..bind(skip);
        } else {
          assembler
            ..jumpIf(.parity, label)
            ..jumpIf(.notEqual, label);
        }
    }
  }

  void _integer(IntOp op, int d, int l, int r) {
    switch (op) {
      case .add:
        assembler.lea(d, Memory(l, index: r));
      case .sub:
        _through(.sub, d, l, r);
      case .mul:
        if (d == r) {
          assembler.imul(d, l);
        } else {
          _copy(d, l);
          assembler.imul(d, r);
        }
      case .div:
        _divide(d, l, r, wantsRest: false);
      case .rem:
        _divide(d, l, r, wantsRest: true);
      case .and:
        _commute(.and, d, l, r);
      case .or:
        _commute(.or, d, l, r);
      case .xor:
        _commute(.xor, d, l, r);
      case .shl:
        _shift(.shl, d, l, r);
      case .sar:
        _shift(.sar, d, l, r);
      case .shr:
        _shift(.shr, d, l, r);
    }
  }

  void _copy(int d, int m) {
    if (d != m) assembler.mov(d, m);
  }

  void _commute(Alu op, int d, int l, int r) {
    if (d == r) {
      assembler.binary(op, d, l);
    } else {
      _copy(d, l);
      assembler.binary(op, d, r);
    }
  }

  void _through(Alu op, int d, int l, int r) {
    if (d != r || d == l) {
      _copy(d, l);
      assembler.binary(op, d, r);
      return;
    }
    assembler
      ..mov(_rax, l)
      ..binary(op, _rax, r)
      ..mov(d, _rax);
  }

  /// The count has to be in rcx, which is kept elsewhere meanwhile.
  void _shift(Shift op, int d, int l, int r) {
    const kept = leftScratch;
    assembler
      ..mov(_rax, l)
      ..mov(kept, _rcx);
    _copy(_rcx, r);
    assembler
      ..shiftByCl(op, _rax)
      ..mov(_rcx, kept)
      ..mov(d, _rax);
  }

  /// Divides rdx and rax. The first one is kept elsewhere meanwhile.
  ///
  /// The processor cannot divide by -1 where the result is too large.
  void _divide(int d, int l, int r, {required bool wantsRest}) {
    const kept = leftScratch, result = rightScratch;
    final divisor = r == _rdx ? rightScratch : r;
    final special = CodeLabel(), done = CodeLabel();
    assembler.mov(_rax, l);
    _copy(divisor, r);
    assembler
      ..mov(kept, _rdx)
      ..binaryImmediate(.cmp, divisor, -1)
      ..jumpIf(.equal, special)
      ..cqo()
      ..idiv(divisor)
      ..jump(done)
      ..bind(special)
      ..neg(_rax)
      ..constant(_rdx, 0)
      ..bind(done)
      ..mov(result, wantsRest ? _rdx : _rax)
      ..mov(_rdx, kept)
      ..mov(d, result);
  }

  void _float(FloatOp op, int d, int l, int r) {
    final (code, commutes) = switch (op) {
      .add => (Sse.addsd, true),
      .sub => (Sse.subsd, false),
      .mul => (Sse.mulsd, true),
      .div => (Sse.divsd, false),
    };
    if (d == r && d != l) {
      if (commutes) {
        assembler.sse(code, d, l);
        return;
      }
      // It is no scratch register, as results are only in the first of those.
      assembler.sse(.movapd, rightFloatScratch, r);
      r = rightFloatScratch;
    }
    if (d != l) assembler.sse(.movapd, d, l);
    assembler.sse(code, d, r);
  }

  void _negate(int d, int n) {
    assembler
      ..constant(_rax, -0x8000000000000000)
      ..bitsToFloat(rightFloatScratch, _rax);
    if (d != n) assembler.sse(.movapd, d, n);
    assembler.sse(.xorpd, d, rightFloatScratch);
  }

  /// All but `ne` are false when an operand is NaN, which looks like being
  /// below and equal.
  void _compareFloats(Relation relation, int d, int l, int r) {
    switch (relation) {
      case .lt || .le:
        assembler
          ..sse(.ucomisd, r, l)
          ..setByte(_rax, relation == .lt ? .above : .aboveOrEqual);
      case .gt || .ge:
        assembler
          ..sse(.ucomisd, l, r)
          ..setByte(_rax, relation == .gt ? .above : .aboveOrEqual);
      case .eq || .ne:
        final isEqual = relation == .eq;
        assembler
          ..sse(.ucomisd, l, r)
          ..setByte(_rax, isEqual ? .equal : .notEqual)
          ..setByte(rightScratch, isEqual ? .noParity : .parity)
          ..binary(isEqual ? .and : .or, _rax, rightScratch);
      default:
        throw StateError('Unchecked float comparison: $relation');
    }
    assembler.extendByte(d, _rax);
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
        _copy(d, n);
    }
  }

  static X64Condition _condition(Relation relation) => switch (relation) {
    .eq => .equal,
    .ne => .notEqual,
    .lt => .less,
    .le => .lessOrEqual,
    .gt => .greater,
    .ge => .greaterOrEqual,
    .ult => .below,
    .ule => .belowOrEqual,
    .ugt => .above,
    .uge => .aboveOrEqual,
  };
}
