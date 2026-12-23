/// Emits functions in LIR as AArch64 machine code.
library;

import 'dart:typed_data';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_isa/allocation.dart' show emitSplit, holdConstants;
import 'package:dartc_object/dartc_object.dart';

import 'src/allocation.dart' show ordinaryRegisters;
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
  return emitSplit(joinTests(function), ordinaryRegisters, symbol, symbolOf, (
    function,
    symbol,
    symbolOf,
    last,
  ) {
    final held = holdConstants(function, needsRegister);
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
