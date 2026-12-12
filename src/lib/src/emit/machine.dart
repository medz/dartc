import 'package:dartc_compiler/lir.dart';

import 'allocate.dart';
import 'code.dart';
import 'selection.dart';

/// What runs a program on Linux, given its function and what it starts with.
const linuxMainSymbol = '__libc_start_main';

/// References and pointers occupy a machine word.
extension MachineAccess on Width {
  Access get access => switch (this) {
    .i8 => .i8,
    .u8 => .u8,
    .i16 => .i16,
    .u16 => .u16,
    .i32 => .i32,
    .u32 => .u32,
    .i64 || .ref || .ptr => .i64,
    .f32 => .f32,
    .f64 => .f64,
  };
}

/// Registers that a kind of processor has for what functions do with them.
final class const MachineRegisters({
  /// Those that values may occupy.
  required final Map<RegisterBank, RegisterSet> values,

  /// Those that pass arguments, in order.
  required final Map<RegisterBank, List<int>> arguments,

  /// Those that hold results.
  required final Map<RegisterBank, int> results,

  /// Those that hold operands and results which have no register, within one
  /// operation.
  required final Map<RegisterBank, List<int>> operands,

  /// Those that hold values on the way from one place to another: of a cycle,
  /// and between stack words.
  required final Map<RegisterBank, int> cycles,
  required final int carrier,

  /// Those that hold what is called or continued at, and the frame for that.
  required final int callee,
  required final int resumedFrame,

  /// Those where an exception and its trace are when they are caught, which are
  /// the first ones that pass arguments.
  required final List<int> caught,

  /// The one that has where the data of the isolate is, which calls of C keep
  /// and values never occupy.
  required final int isolate,

  /// The one that stores read as zero, if there is one.
  final int? zero,
}) {
  /// Where a call's arguments are passed, in order.
  ///
  /// The stack has those without a register, in order. This agrees with what
  /// systems do for 64-bit values.
  List<Location> argumentLocations(LirSignature signature, StackArea area) {
    final used = {for (final bank in RegisterBank.values) bank: 0};
    var words = 0;
    Location next(RegisterBank bank) {
      final registers = arguments[bank]!, index = used[bank]!;
      if (index == registers.length) return OnStack(area, words++);
      used[bank] = index + 1;
      return InRegister(bank, registers[index]);
    }

    return [for (final type in signature.parameters) next(.of(type))];
  }

  /// How many of a call's arguments are passed on the stack.
  int stackWords(LirSignature signature) {
    var words = 0, floats = 0;
    for (final type in signature.parameters) {
      type == .f64 ? floats++ : words++;
    }
    return _excess(words, .word) + _excess(floats, .float);
  }

  int _excess(int count, RegisterBank bank) {
    final registers = arguments[bank]!.length;
    return count > registers ? count - registers : 0;
  }

  /// The register holding a call's result.
  Location resultLocation(LirType type) {
    final bank = RegisterBank.of(type);
    return InRegister(bank, results[bank]!);
  }
}

/// The largest frames that may reach below the limit of the stack, where there
/// is much more.
const littleFrame = 4096;

/// What a kind of processor does for functions.
///
/// From the stack pointer up, a frame holds outgoing arguments, spilled values,
/// preserved registers and the saved frame and return addresses.
abstract class Machine() implements Abilities {
  Assembler get assembler;

  /// Offsets from this machine's isolate register.
  Map<String, int> isolated = const {};

  MachineRegisters get registers;

  @override
  int? isolateDisplacement(String symbol, Width width, int offset) {
    final base = isolated[symbol];
    if (base == null) return null;
    final at = base + offset;
    return takesDisplacement(width, at) ? at : null;
  }

  /// Whether one memory instruction can encode [offset] after its base.
  bool takesDisplacement(Width width, int offset);

  /// Where the next instruction will be.
  int get offset => assembler.offset;

  /// The function that makes the call which a block describes.
  void emitNativeCall();

  /// The functions of C that programs can make.
  void emitCallbacks();

  /// A function of C whose work [target] does.
  void emitExport(String target);

  /// What Linux starts, which runs [main].
  void emitLinuxEntry(String main);

  /// Makes a frame of [bytes], after calling a function that throws unless the
  /// stack has so many left if it [checksStack], or a little less. Calls
  /// [onCheck] after that call.
  void enter(
    int bytes, {
    required bool checksStack,
    required void Function() onCheck,
  });

  /// Tests the same limit as [enter] before changing the stack pointer.
  void checkFrameSpace(int bytes, CodeLabel overflow);

  CodeLabel? _overflow;
  int _overflowPC = 0;

  /// A failed stack check has an ordinary frame, no live roots and no handler.
  void overflowIfBelow(int reach, void Function() onCheck) {
    final last = _overflow;
    if (last != null && offset - _overflowPC <= reach) {
      jumpIfBelow(last, holds: true);
      return;
    }
    final enough = CodeLabel();
    jumpIfBelow(enough, holds: false);
    final failed = CodeLabel();
    bind(failed);
    _overflow = failed;
    _overflowPC = offset;
    call(stackOverflowSymbol, LirSignature(const []));
    onCheck();
    bind(enough);
  }

  /// Branches on the unsigned comparison just emitted.
  void jumpIfBelow(CodeLabel target, {required bool holds});

  /// Restores the caller's frame if this function made one, and returns.
  void leave({required bool hasFrame});

  /// Finds the stack again in a frame of [bytes].
  void restoreStack(int bytes);

  void copy(InRegister from, InRegister to);

  /// Makes [register] have [value].
  void constant(int register, int value) => assembler.constant(register, value);

  /// Loads or stores a word at any [offset] from the stack pointer, or from the
  /// frame address if [fromFrame].
  void access(
    InRegister register,
    int offset, {
    required bool fromFrame,
    required bool store,
  });

  /// As above, words that are one after the other from [offset] on.
  void accessAll(List<InRegister> registers, int offset, {required bool store});

  void call(String symbol, LirSignature signature);
  void callRegister(int register);

  /// Tail-dispatches with the original arguments and call return address.
  void emitDispatchStub(LirDispatchStub stub);

  /// Makes the register of the isolate have where the data of the program's
  /// first isolate is, or else what the word at the first argument has.
  void enterIsolate({bool fromArgument = false});

  /// Continues at the address in one register with a frame in another.
  void resume();

  void bind(CodeLabel label) => assembler.bind(label);
  void jump(CodeLabel label) => assembler.jump(label);

  /// Jumps if [register] is 0, or only if it is not.
  void jumpIfZero(int register, CodeLabel label, {required bool isZero});

  /// Jumps if [comparison] of [operands] [holds], or only if it does not. The
  /// right one is [immediate] if that is given.
  void jumpIf(
    Compare comparison,
    List<int> operands,
    CodeLabel label, {
    required bool holds,
    int? immediate,
  });

  /// Stops the program, where code never comes.
  void breakpoint() => assembler.breakpoint();

  /// Computes [instruction] into [result], which may equal any operand. What is
  /// on its right is [immediate] if that is given, and its index is a number of
  /// what it loads if it [isScaled].
  void operation(
    LirInstruction instruction,
    int result,
    List<int> operands, {
    int? immediate,
    int? displacement,
    bool isScaled = false,
  });

  /// Stores register [value] at [base] plus the register [index], if any, which
  /// is a number of what it stores if it [isScaled].
  void store(
    Store store,
    int base,
    int? index,
    int value, {
    bool isScaled = false,
  });
}
