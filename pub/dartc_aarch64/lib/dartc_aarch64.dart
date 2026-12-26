/// Emits functions in LIR as AArch64 machine code.
library;

import 'dart:typed_data';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_isa/allocation.dart'
    show RegisterFile, emitSplit, holdConstants, joinHalves;
import 'package:dartc_isa/dartc_isa.dart' show Isa;
import 'package:dartc_object/dartc_object.dart';

import 'assembler.dart';
import 'src/allocation.dart' show ordinaryRegisters;
import 'src/cipher_keys.dart';
import 'src/ciphers.dart';
import 'src/emitter.dart';
import 'src/joined.dart';

export 'src/allocation.dart' show ordinaryRegisters;

/// Compiles [function] to the code of [symbol], following the AArch64
/// procedure call standard. It calls each function by the symbol [symbolOf]
/// gives. With [lse], an atomic exchange uses the architecture extension
/// inline. Otherwise they call the target's atomic increment service. Windows
/// needs to know how to undo each frame, and has the block of the thread in the
/// register that belongs to the platform.
Fragment compileFunction(
  LirFunction function,
  String symbol,
  String Function(Declaration) symbolOf, {
  Set<String> pageStarts = const {},
  Map<String, int> isolated = const {},
  bool lse = false,
  bool isWindows = false,
  bool frameRoots = false,
}) {
  final keyed = addKeysFirst(joinTests(function));
  return emitSplit(keyed, ordinaryRegisters, symbol, symbolOf, (
    function,
    symbol,
    symbolOf,
    last,
  ) {
    final held = joinHalves(holdConstants(function, needsRegister));
    Fragment? emit({required bool far}) => FunctionEmitter(
      held,
      symbol,
      symbolOf,
      last: last,
      pageStarts: pageStarts,
      lse: lse,
      isWindows: isWindows,
      frameRoots: frameRoots,
      isolated: isolated,
      far: far,
    ).emit();
    return emit(far: false) ?? emit(far: true)!;
  });
}

/// A dynamic import jumps through its eight-byte slot, using the ABI's x16.
const arm64StubBytes = 12;
Uint8List arm64Stubs(List<String> names, int address, int slots) {
  final code = ByteData(names.length * arm64StubBytes);
  for (final (i, name) in names.indexed) {
    final at = i * arm64StubBytes, slot = slots + i * 8;
    code
      ..setUint32(
        at,
        0x90000010 | arm64PageField(address + at, slot, name),
        .little,
      )
      ..setUint32(at + 4, 0xf9400210 | ((slot & 0xfff) >> 3) << 10, .little)
      ..setUint32(at + 8, 0xd61f0200, .little);
  }
  return code.buffer.asUint8List();
}

/// AArch64 under the procedure call standard. With [lse], every processor of
/// the platform has the atomic instructions of ARMv8.1, and with [ciphers] those
/// that [cipherInstructions] asks for. Code that dartc places
/// itself finds [pageStarts] at the start of a page.
final class Arm64Isa({
  required final bool lse,
  required final bool ciphers,
  required final bool isWindows,
  required final bool packs,
  final Set<String> pageStarts = const {},
}) implements Isa {
  @override
  int get instructionBytes => 4;

  @override
  RegisterFile get registers => ordinaryRegisters;

  @override
  ({bool words, bool unsigned}) get laneOrders => (words: true, unsigned: true);

  @override
  int get bankWords => arm64BankWords;

  @override
  CatchMark get catchMark => arm64CatchMark;

  @override
  Map<String, int> get storage =>
      _asksKernel ? const {cipherState: 4} : const {};

  @override
  Fragment compile(
    LirFunction function,
    String symbol,
    String Function(Declaration) symbolOf, {
    Map<String, int> isolated = const {},
    bool hostLinked = false,
    bool frameRoots = false,
  }) => compileFunction(
    function,
    symbol,
    symbolOf,
    isolated: isolated,
    frameRoots: frameRoots,
    lse: lse,
    isWindows: isWindows,
    pageStarts: hostLinked ? const {} : pageStarts,
  );

  @override
  List<Fragment> compileChoices(
    LirFunction function,
    String symbol,
    String Function(Declaration) symbolOf, {
    Map<String, int> isolated = const {},
    bool hostLinked = false,
    bool frameRoots = false,
  }) => [
    compile(
      function,
      symbol,
      symbolOf,
      isolated: isolated,
      hostLinked: hostLinked,
      frameRoots: frameRoots,
    ),
  ];

  @override
  void pack(List<Fragment> functions) {
    if (packs) packArm64Functions(functions);
  }

  @override
  Fragment throwObject(
    String symbol, {
    required String search,
    required int saved,
    required String anchor,
    required int? caught,
  }) => arm64Throw(
    symbol,
    search: search,
    saved: saved,
    anchor: anchor,
    caught: caught,
  );

  @override
  Fragment throwOutward(String symbol, {required String thrower}) =>
      arm64ThrowOutward(symbol, thrower: thrower);

  @override
  Fragment trampolines(String symbol) => arm64Trampolines(symbol);

  @override
  Fragment enterC(
    String symbol, {
    required int? suspended,
    required bool leaves,
  }) => arm64EnterC(symbol, suspended: suspended, leaves: leaves);

  @override
  Fragment returnFromC(String symbol, {required int? suspended}) =>
      arm64ReturnFromC(symbol, suspended: suspended);

  @override
  Fragment? compareExchange(String symbol) =>
      lse ? null : arm64CompareExchange(symbol);

  @override
  Map<String, Fragment Function()> get services => {
    if (!ciphers)
      _ciphers: () => _asksKernel
          ? linuxCipherProbe(_ciphers)
          : windowsCipherProbe(_ciphers),
  };

  static const _ciphers = 'dartc:processor.cipherInstructions';
  bool get _asksKernel => !ciphers && !isWindows;

  @override
  Uint8List? constant(String symbol) => null;
}
