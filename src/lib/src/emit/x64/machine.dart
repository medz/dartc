import 'package:dartc_compiler/heap.dart' show CallBlock, Callbacks;
import 'package:dartc_compiler/lir.dart';

import '../allocate.dart';
import '../machine.dart';
import 'assembler.dart';
import 'operations.dart';
import 'registers.dart';

const _rax = X64Assembler.rax, _rcx = X64Assembler.rcx;
const _rdx = X64Assembler.rdx, _rsp = X64Assembler.rsp;
const _rbp = X64Assembler.rbp, _rdi = X64Assembler.rdi;
const _rsi = X64Assembler.rsi, _r9 = X64Assembler.r9;
const _r10 = X64Assembler.r10, _r11 = X64Assembler.r11;

/// A register that calls keep, for the block.
const _block = X64Assembler.rbx;

final List<int> _words = x64Registers.arguments[RegisterBank.word]!;
final List<int> _floats = x64Registers.arguments[RegisterBank.float]!;
const _resultWords = [_rax, _rdx], _resultFloats = [0, 1];

Memory _inBlock(int base, int place, int index) =>
    Memory(base, offset: place + index * 8);

/// What x64 processors do for functions, some of which are [_externals].
final class X64Machine(super.assembler, final Set<String> _externals)
    extends X64Operations {
  @override
  MachineRegisters get registers => x64Registers;

  @override
  void enter(
    int bytes, {
    required bool checksStack,
    required void Function() onCheck,
  }) {
    assembler
      ..push(_rbp)
      ..mov(_rbp, _rsp);
    if (checksStack) {
      assembler
        ..lea(rightScratch, Memory(_rbp, offset: -bytes))
        ..cmpSymbol(rightScratch, stackLimitSymbol);
      // Each two-byte local branch can grow to at most six bytes.
      overflowIfBelow(1 << 29, onCheck);
    }
    if (bytes > 0) assembler.subStack(bytes);
  }

  @override
  void checkFrameSpace(int bytes, covariant Label overflow) {
    assembler
      ..lea(rightScratch, Memory(_rsp, offset: -8 - bytes))
      ..cmpSymbol(rightScratch, stackLimitSymbol)
      ..jumpIf(.below, overflow);
  }

  @override
  void jumpIfBelow(covariant Label target, {required bool holds}) =>
      assembler.jumpIf(holds ? .below : .aboveOrEqual, target);

  @override
  void leave({required bool hasFrame}) {
    if (hasFrame) assembler.leave();
    assembler.ret();
  }

  @override
  void restoreStack(int bytes) =>
      assembler.lea(_rsp, Memory(_rbp, offset: -bytes));

  @override
  void copy(InRegister from, InRegister to) => from.bank == .word
      ? assembler.mov(to.number, from.number)
      : assembler.fmov(to.number, from.number);

  @override
  void constant(int register, int value) => assembler.constant(register, value);

  @override
  bool takesImmediate(IntOp op, int value) => switch (op) {
    .add ||
    .sub ||
    .mul ||
    .and ||
    .or ||
    .xor => X64Assembler.isImmediate(value) && X64Assembler.isImmediate(-value),
    .shl || .sar || .shr => value >= 0 && value < 64,
    .div || .rem => false,
  };

  @override
  bool comparesImmediate(int value) => X64Assembler.isImmediate(value);

  @override
  void access(
    InRegister register,
    int offset, {
    required bool fromFrame,
    required bool store,
  }) {
    final at = Memory(fromFrame ? _rbp : _rsp, offset: offset);
    final float = register.bank == .float;
    store
        ? assembler.store(register.number, at, float: float)
        : assembler.load(register.number, at, float: float);
  }

  @override
  void accessAll(
    List<InRegister> registers,
    int offset, {
    required bool store,
  }) {
    for (final (i, register) in registers.indexed) {
      access(register, offset + i * 8, fromFrame: false, store: store);
    }
  }

  @override
  void emitDispatchStub(LirDispatchStub stub) {
    final (table: tableSymbol, :row, :smallIntegerClass) = stub;
    const table = _r11, number = _rax;
    if (smallIntegerClass case final integer?) {
      final haveNumber = label();
      assembler
        ..constant(number, integer)
        ..testByteImmediate(_rdi, 1)
        ..jumpIf(.notEqual, haveNumber)
        ..loadWidth(.u32, number, const Memory(_rdi))
        ..bind(haveNumber);
    } else {
      assembler.loadWidth(.u32, number, const Memory(_rdi));
    }
    var displacement = row * 4;
    if (!X64Assembler.isImmediate(displacement)) {
      // The indexed load takes a signed 32-bit displacement.
      assembler
        ..constant(_r10, row)
        ..binary(.add, number, _r10);
      displacement = 0;
    }
    assembler
      ..address(table, tableSymbol)
      ..loadWidth(
        .i32,
        _rax,
        Memory(table, offset: displacement, index: number, shift: 2),
      )
      ..binary(.add, _rax, table)
      ..unary(.jmp, _rax);
  }

  @override
  void call(String symbol, LirSignature signature) {
    // Functions with variable arguments are told how many are doubles.
    if (_externals.contains(symbol)) {
      final floats = signature.parameters.where((type) => type == .f64).length;
      assembler.constant(_rax, floats);
    }
    assembler.call(symbol);
  }

  @override
  void callRegister(int register) => assembler.unary(.call, register);

  @override
  void enterIsolate({bool fromArgument = false}) {
    if (assembler.isolated.isEmpty) return;
    if (fromArgument) {
      assembler.load(x64Registers.isolate, Memory(X64Assembler.rdi));
    } else {
      assembler.address(x64Registers.isolate, isolateSymbol);
    }
  }

  @override
  void resume() => assembler
    ..mov(_rbp, x64Registers.resumedFrame)
    ..unary(.jmp, x64Registers.callee);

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
  }) => assembler
    ..binary(.test, register, register)
    ..jumpIf(isZero ? .equal : .notEqual, label);

  @override
  void breakpoint() => assembler.breakpoint();

  /// Emits the function that makes the call which a block describes.
  ///
  /// It keeps the frame of the call before 8 bytes below its own, where the
  /// collector finds it.
  @override
  void emitNativeCall() {
    const kept = Memory(_rbp, offset: -16), before = Memory(_rbp, offset: -8);
    assembler
      ..push(_rbp)
      ..mov(_rbp, _rsp)
      ..subStack(16)
      ..store(_block, kept)
      ..mov(_block, _rdi)
      ..loadSymbol(_r10, nativeFrameSymbol)
      ..store(_r10, before)
      ..storeSymbol(_rbp, nativeFrameSymbol);
    _copyStack();
    for (final (i, register) in _words.indexed) {
      assembler.load(register, _inBlock(_block, CallBlock.words, i));
    }
    for (final (i, register) in _floats.indexed) {
      final from = _inBlock(_block, CallBlock.floats, i);
      assembler.load(register, from, float: true);
    }
    assembler
      ..load(_r11, const Memory(_block, offset: CallBlock.target))
      // How many doubles there may be, for variable arguments.
      ..constant(_rax, _floats.length)
      ..unary(.call, _r11);
    for (final (i, register) in _resultWords.indexed) {
      assembler.store(register, _inBlock(_block, CallBlock.resultWords, i));
    }
    for (final (i, register) in _resultFloats.indexed) {
      final to = _inBlock(_block, CallBlock.resultFloats, i);
      assembler.store(register, to, float: true);
    }
    assembler
      ..load(_r10, before)
      ..storeSymbol(_r10, nativeFrameSymbol)
      ..load(_block, kept)
      ..leave()
      ..ret();
  }

  /// Copies what is passed on the stack.
  void _copyStack() {
    const bytes = _rcx, word = _r10;
    final loop = Label(), done = Label();
    assembler
      ..load(bytes, const Memory(_block, offset: CallBlock.stackBytes))
      ..binary(.sub, _rsp, bytes)
      ..bind(loop)
      ..binary(.test, bytes, bytes)
      ..jumpIf(.equal, done)
      ..load(
        word,
        const Memory(_block, offset: CallBlock.stack - 8, index: bytes),
      )
      ..store(word, const Memory(_rsp, offset: -8, index: bytes))
      ..lea(bytes, const Memory(bytes, offset: -8))
      ..jump(loop)
      ..bind(done);
  }

  /// Emits the functions of C that programs can make.
  @override
  void emitCallbacks() {
    const number = _rax;
    final common = Label();
    for (var i = 0; i < Callbacks.count; i++) {
      final start = assembler.offset;
      assembler.callLabel(common);
      while (assembler.offset < start + Callbacks.entryBytes) {
        assembler.nop();
      }
    }
    // Where the call would return to tells which one it is.
    assembler
      ..bind(common)
      ..pop(number)
      ..address(_r11, callbacksSymbol)
      ..binary(.sub, number, _r11)
      ..shiftImmediate(.shr, number, 3);
    _enterBlock();
    assembler
      ..mov(_rdi, number)
      ..mov(_rsi, _rsp)
      // Above the saved frame and return addresses.
      ..lea(_rdx, const Memory(_rbp, offset: 16))
      ..call(callbackEntrySymbol);
    _leaveBlock();
  }

  /// Emits a function of C whose work [target] does.
  @override
  void emitExport(String target) {
    _enterBlock();
    assembler
      ..mov(_rdi, _rsp)
      ..lea(_rsi, const Memory(_rbp, offset: 16))
      ..call(target);
    _leaveBlock();
  }

  /// Makes a frame with the block of a call, which has what is in registers.
  void _enterBlock() {
    assembler
      ..push(_rbp)
      ..mov(_rbp, _rsp)
      ..subStack(CallBlock.stack);
    for (final (i, register) in _words.indexed) {
      assembler.store(register, _inBlock(_rsp, CallBlock.words, i));
    }
    for (final (i, register) in _floats.indexed) {
      final to = _inBlock(_rsp, CallBlock.floats, i);
      assembler.store(register, to, float: true);
    }
  }

  /// Returns with the results that the block has.
  void _leaveBlock() {
    for (final (i, register) in _resultWords.indexed) {
      assembler.load(register, _inBlock(_rsp, CallBlock.resultWords, i));
    }
    for (final (i, register) in _resultFloats.indexed) {
      final from = _inBlock(_rsp, CallBlock.resultFloats, i);
      assembler.load(register, from, float: true);
    }
    assembler
      ..leave()
      ..ret();
  }

  /// Emits what Linux starts, where the stack has the program's arguments. It
  /// runs [main].
  @override
  void emitLinuxEntry(String main) => assembler
    ..constant(_rbp, 0)
    ..mov(_r9, _rdx)
    ..load(_rsi, const Memory(_rsp))
    ..lea(_rdx, const Memory(_rsp, offset: 8))
    ..mov(_rax, _rsp)
    ..alignStack()
    ..push(_rax)
    // The last argument, where the stack ends.
    ..push(_rax)
    ..address(_rdi, main)
    ..constant(_rcx, 0)
    ..constant(X64Assembler.r8, 0)
    ..call(linuxMainSymbol)
    ..breakpoint();
}
