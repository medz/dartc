import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/src/emit/arm64/assembler.dart';
import 'package:dartc_compiler/src/emit/arm64/machine.dart';
import 'package:dartc_compiler/src/emit/liveness.dart';
import 'package:dartc_compiler/src/emit/selection.dart';

/// The live ranges of [function] for ARM64.
Liveness livenessOf(LirFunction function) =>
    Liveness(function, Selection(function, Arm64Machine(Arm64Assembler())));
