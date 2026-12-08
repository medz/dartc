import 'dart:typed_data';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_object/dartc_object.dart';

import 'src/allocation.dart' show preserved;
import 'src/emitter.dart';

/// The most parameters of a function here, which are those passed in
/// registers.
const maxParameters = 8;

/// The most values of a function, whose slots, after the preserved registers,
/// are reached by single loads and stores.
final maxValues = 4095 - preserved.length;

/// A frame record and at most one word per LIR value, for its spill or a
/// distinct saved register. Integer initializers have no stack buffers. Count
/// even tail transfers and frameless leaves as full calls for this bound.
int integerFrameBound(int lirValues) => 16 + ((8 * lirValues + 15) & -16);

/// Compiles [function] to the code of [symbol], following the AArch64
/// procedure call standard. It calls each function by the symbol [symbolOf]
/// gives.
Fragment compileFunction(
  LirFunction function,
  String symbol,
  String Function(Declaration) symbolOf, {
  String? rootIsolate,
}) =>
    FunctionEmitter(
      function,
      symbol,
      symbolOf,
      rootIsolate: rootIsolate,
    ).emit() ??
    FunctionEmitter(
      function,
      symbol,
      symbolOf,
      far: true,
      rootIsolate: rootIsolate,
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

/// The split signed ADRP immediate between two addresses in the same image.
int arm64PageField(int at, int target, String symbol) {
  final pages = (target >> 12) - (at >> 12);
  if (pages.bitLength >= 21) {
    throw RangeError('ADRP to $symbol is out of range.');
  }
  final field = pages & 0x1fffff;
  return (field & 3) << 29 | (field >> 2) << 5;
}
