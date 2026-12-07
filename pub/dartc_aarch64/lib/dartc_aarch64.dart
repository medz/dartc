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

/// Compiles [function] to the code of [symbol], following the AArch64
/// procedure call standard. It calls each function by the symbol [symbolOf]
/// gives.
Fragment compileFunction(
  LirFunction function,
  String symbol,
  String Function(Declaration) symbolOf,
) =>
    FunctionEmitter(function, symbol, symbolOf).emit() ??
    FunctionEmitter(function, symbol, symbolOf, far: true).emit()!;
