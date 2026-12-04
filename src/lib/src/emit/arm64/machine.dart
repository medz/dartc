import 'package:dartc_compiler/heap.dart' show CallBlock, Callbacks;
import 'package:dartc_compiler/lir.dart';

import '../allocate.dart';
import '../machine.dart';
import 'assembler.dart';
import 'operations.dart';
import 'registers.dart';

const _frame = Arm64Assembler.frame, _stack = Arm64Assembler.stack;

/// A register that calls keep, for the block.
const _block = 19;

const _scratch = 9, _from = 10, _to = 11, _word = 12, _function = 16;
const _saved = 16;

/// What ARM64 processors do for functions.
final class Arm64Machine(
  super.assembler, [
  final Map<String, int> _dispatchStubs = const {},
]) extends Arm64Operations {
  @override
  MachineRegisters get registers => arm64Registers;

  @override
  void enter(
    int bytes, {
    required bool checksStack,
    required void Function() onCheck,
  }) {
    assembler
      ..pushFrame()
      ..addImmediate(_frame, _stack, 0);
    if (checksStack) _checkStack(bytes, onCheck);
    if (bytes > 0) restoreStack(bytes);
  }

  void _checkStack(int bytes, void Function() onCheck) {
    var lowest = _frame;
    // There is more below the limit than little frames take.
    if (bytes > littleFrame) {
      lowest = rightScratch;
      _frameBottom(lowest, bytes);
    }
    assembler
      ..loadSymbol(farScratch, stackLimitSymbol)
      ..cmp(lowest, farScratch);
    // B.cond has a signed 19-bit displacement in words.
    overflowIfBelow(1 << 20, onCheck);
  }

  @override
  void checkFrameSpace(int bytes, covariant Label overflow) {
    final distance = 16 + (bytes > littleFrame ? bytes : 0);
    _frameBottom(rightScratch, distance, from: _stack);
    assembler
      ..loadSymbol(farScratch, stackLimitSymbol)
      ..cmp(rightScratch, farScratch)
      ..jumpIf(.lo, overflow, holds: true);
  }

  @override
  void jumpIfBelow(covariant Label target, {required bool holds}) =>
      assembler.jumpIf(.lo, target, holds: holds);

  @override
  void leave({required bool hasFrame}) {
    if (hasFrame) {
      assembler
        ..addImmediate(_stack, _frame, 0)
        ..popFrame();
    }
    assembler.ret();
  }

  @override
  void restoreStack(int bytes) => _frameBottom(_stack, bytes);

  void _frameBottom(int register, int bytes, {int from = _frame}) {
    if (Arm64Assembler.isAddable(-bytes)) {
      assembler.addSigned(register, from, -bytes);
    } else {
      assembler
        ..constant(rightScratch, bytes)
        ..subExtended(register, from, rightScratch);
    }
  }

  @override
  void copy(InRegister from, InRegister to) => from.bank == .word
      ? assembler.mov(to.number, from.number)
      : assembler.fmov(to.number, from.number);

  @override
  void constant(int register, int value) => assembler.constant(register, value);

  @override
  bool takesImmediate(IntOp op, int value) => switch (op) {
    .add || .sub => Arm64Assembler.isAddable(value),
    .mul => value > 0 && value & (value - 1) == 0,
    .and || .or || .xor => Arm64Assembler.maskOf(value) != null,
    .shl || .sar || .shr => value >= 0 && value < 64,
    .div || .rem => false,
  };

  @override
  bool comparesImmediate(int value) => Arm64Assembler.isSmall(value);

  @override
  void access(
    InRegister register,
    int offset, {
    required bool fromFrame,
    required bool store,
  }) {
    final base = fromFrame ? _frame : _stack;
    final number = register.number, float = register.bank == .float;
    if (offset <= Arm64Assembler.maxOffset) {
      store
          ? assembler.store(number, base, offset, float: float)
          : assembler.load(number, base, offset, float: float);
      return;
    }
    assembler.constant(farScratch, offset);
    store
        ? assembler.storeIndexed(number, base, farScratch, float: float)
        : assembler.loadIndexed(number, base, farScratch, float: float);
  }

  @override
  void accessAll(
    List<InRegister> registers,
    int offset, {
    required bool store,
  }) {
    for (var i = 0; i < registers.length; i++) {
      final InRegister(:bank, :number) = registers[i];
      final at = offset + i * 8;
      final next = registers.elementAtOrNull(i + 1);
      if (next?.bank != bank || !Arm64Assembler.pairReaches(at)) {
        access(registers[i], at, fromFrame: false, store: store);
        continue;
      }
      final other = next!.number, float = bank == .float;
      store
          ? assembler.storePair(number, other, _stack, at, float: float)
          : assembler.loadPair(number, other, _stack, at, float: float);
      i++;
    }
  }

  @override
  void emitDispatchStub(LirDispatchStub stub) {
    final (table: tableSymbol, :row, :smallIntegerClass) = stub;
    const number = leftScratch, table = farScratch, target = calleeScratch;
    if (smallIntegerClass == null) {
      assembler.loadWidth(.u32, number, 0, 0);
    } else {
      final small = label(), haveNumber = label();
      assembler
        ..andMask(rightScratch, 0, Arm64Assembler.maskOf(1)!)
        ..jumpIfZero(rightScratch, small, isZero: false)
        ..loadWidth(.u32, number, 0, 0)
        ..jump(haveNumber)
        ..bind(small)
        ..constant(number, smallIntegerClass)
        ..bind(haveNumber);
    }
    if (row != 0) {
      if (Arm64Assembler.isAddable(row)) {
        assembler.addSigned(number, number, row);
      } else {
        assembler
          ..constant(rightScratch, row)
          ..add(number, number, rightScratch);
      }
    }
    assembler
      ..address(table, tableSymbol)
      ..loadWidthAt(.i32, target, table, number, isScaled: true)
      ..add(target, table, target)
      ..jumpRegister(target);
  }

  @override
  void call(String symbol, LirSignature signature) {
    // Dispatch stubs precede their calls. BL reaches back 2^25 words.
    if (_dispatchStubs[symbol] case final at? when offset - at > (1 << 27)) {
      assembler
        ..address(calleeScratch, symbol)
        ..callRegister(calleeScratch);
    } else {
      assembler.call(symbol);
    }
  }

  @override
  void callRegister(int register) => assembler.callRegister(register);

  @override
  void enterIsolate({bool fromArgument = false}) {
    if (assembler.isolated.isEmpty) return;
    if (fromArgument) {
      assembler.load(arm64Registers.isolate, 0, 0);
    } else {
      assembler.address(arm64Registers.isolate, isolateSymbol);
    }
  }

  @override
  void resume() => assembler
    ..mov(_frame, arm64Registers.resumedFrame)
    ..jumpRegister(arm64Registers.callee);

  @override
  Label label() => Label();

  @override
  void bind(covariant Label label) => assembler.bind(label);

  @override
  void jump(covariant Label label) => assembler.jump(label);

  @override
  void jumpIfZero(
    int register,
    covariant Label label, {
    required bool isZero,
  }) => assembler.jumpIfZero(register, label, isZero: isZero);

  @override
  void jumpIf(
    Compare comparison,
    List<int> operands,
    covariant Label label, {
    required bool holds,
    int? immediate,
  }) {
    final condition = compare(comparison, operands, immediate);
    assembler.jumpIf(condition, label, holds: holds);
  }

  @override
  void breakpoint() => assembler.breakpoint();

  /// Emits the function that makes the call which a block describes.
  ///
  /// It keeps the frame of the call before 8 bytes below its own, where the
  /// collector finds it.
  @override
  void emitNativeCall() {
    const frame = Arm64Assembler.frame, stack = Arm64Assembler.stack;
    assembler
      ..pushFrame()
      ..addImmediate(frame, stack, 0)
      ..addSigned(stack, frame, -_saved)
      ..store(_block, stack, 0)
      ..mov(_block, 0)
      ..address(_scratch, nativeFrameSymbol)
      ..load(_word, _scratch, 0)
      ..store(_word, stack, 8)
      ..store(frame, _scratch, 0);
    _copyStack();
    for (var i = 0; i < 8; i++) {
      assembler
        ..load(i, _block, CallBlock.words + i * 8)
        ..load(i, _block, CallBlock.floats + i * 8, float: true);
    }
    assembler
      ..load(8, _block, CallBlock.resultAddress)
      ..load(_function, _block, CallBlock.target)
      ..callRegister(_function);
    for (var i = 0; i < 2; i++) {
      assembler.store(i, _block, CallBlock.resultWords + i * 8);
    }
    for (var i = 0; i < 4; i++) {
      assembler.store(i, _block, CallBlock.resultFloats + i * 8, float: true);
    }
    assembler
      // Back below the frame, where that of the call before is.
      ..addSigned(stack, frame, -_saved)
      ..load(_word, stack, 8)
      ..address(_scratch, nativeFrameSymbol)
      ..store(_word, _scratch, 0)
      ..load(_block, stack, 0)
      ..addImmediate(stack, frame, 0)
      ..popFrame()
      ..ret();
  }

  /// Copies what is passed on the stack.
  void _copyStack() {
    const stack = Arm64Assembler.stack, bytes = 13;
    final loop = Label(), done = Label();
    assembler
      ..load(bytes, _block, CallBlock.stackBytes)
      ..subExtended(stack, stack, bytes)
      ..addImmediate(_to, stack, 0)
      ..addImmediate(_from, _block, CallBlock.stack)
      ..constant(_scratch, 8)
      ..bind(loop)
      ..jumpIfZero(bytes, done)
      ..load(_word, _from, 0)
      ..store(_word, _to, 0)
      ..addImmediate(_from, _from, 8)
      ..addImmediate(_to, _to, 8)
      ..sub(bytes, bytes, _scratch)
      ..jump(loop)
      ..bind(done);
  }

  /// Emits the functions of C that programs can make.
  @override
  void emitCallbacks() {
    const frame = Arm64Assembler.frame, stack = Arm64Assembler.stack;
    const number = 16;
    final common = Label();
    for (var i = 0; i < Callbacks.count; i++) {
      assembler
        ..movz(number, i, 0)
        ..jump(common);
    }
    assembler.bind(common);
    _enterBlock();
    assembler
      ..mov(0, number)
      ..addImmediate(1, stack, 0)
      // Above the saved frame and return addresses.
      ..addImmediate(2, frame, 16)
      ..call(callbackEntrySymbol);
    _leaveBlock();
  }

  /// Emits a function of C whose work [target] does.
  @override
  void emitExport(String target) {
    const frame = Arm64Assembler.frame, stack = Arm64Assembler.stack;
    _enterBlock();
    assembler
      ..addImmediate(0, stack, 0)
      ..addImmediate(1, frame, 16)
      ..call(target);
    _leaveBlock();
  }

  /// Makes a frame with the block of a call, which has what is in registers.
  void _enterBlock() {
    const frame = Arm64Assembler.frame, stack = Arm64Assembler.stack;
    assembler
      ..pushFrame()
      ..addImmediate(frame, stack, 0)
      ..addSigned(stack, frame, -CallBlock.stack);
    for (var i = 0; i < 8; i++) {
      assembler
        ..store(i, stack, CallBlock.words + i * 8)
        ..store(i, stack, CallBlock.floats + i * 8, float: true);
    }
    assembler.store(8, stack, CallBlock.resultAddress);
  }

  /// Returns with the results that the block has.
  void _leaveBlock() {
    const frame = Arm64Assembler.frame, stack = Arm64Assembler.stack;
    for (var i = 0; i < 2; i++) {
      assembler.load(i, stack, CallBlock.resultWords + i * 8);
    }
    for (var i = 0; i < 4; i++) {
      assembler.load(i, stack, CallBlock.resultFloats + i * 8, float: true);
    }
    assembler
      ..addImmediate(stack, frame, 0)
      ..popFrame()
      ..ret();
  }

  /// Emits what Linux starts, where the stack has the program's arguments. It
  /// runs [main].
  @override
  void emitLinuxEntry(String main) {
    const frame = Arm64Assembler.frame, stack = Arm64Assembler.stack;
    const atEnd = 5, stackEnd = 6;
    assembler
      ..constant(frame, 0)
      ..constant(30, 0)
      ..mov(atEnd, 0)
      ..address(0, main)
      ..load(1, stack, 0)
      ..addImmediate(2, stack, 8)
      ..constant(3, 0)
      ..constant(4, 0)
      ..addImmediate(stackEnd, stack, 0)
      ..call(linuxMainSymbol)
      ..breakpoint();
  }
}
