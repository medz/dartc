import 'dart:typed_data';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_object/dartc_object.dart';

import 'src/emitter.dart';

/// The most parameters of a function here, which are those passed in
/// registers.
const maxParameters = 8;

/// A scaled load or store can reach 4096 stack words. Each spilled value
/// takes one slot and each distinct saved register needs at least one value.
const maxValues = 4096;

/// Emit the same ABI result directly in the caller, with no return.
Uint8List? leafInstructions(LirFunction function) {
  final code = FunctionEmitter(
    function,
    '',
    (d) => d.name,
    fallThrough: true,
  ).emit();
  if (code == null || code.relocations.isNotEmpty) return null;
  return code.code;
}

/// Compiles [function] to the code of [symbol], following the AArch64
/// procedure call standard. It calls each function by the symbol [symbolOf]
/// gives.
Fragment compileFunction(
  LirFunction function,
  String symbol,
  String Function(Declaration) symbolOf, {
  Set<String> pageStarts = const {},
  Map<String, int> isolated = const {},
}) =>
    FunctionEmitter(
      function,
      symbol,
      symbolOf,
      pageStarts: pageStarts,
      isolated: isolated,
    ).emit() ??
    FunctionEmitter(
      function,
      symbol,
      symbolOf,
      pageStarts: pageStarts,
      isolated: isolated,
      far: true,
    ).emit()!;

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
