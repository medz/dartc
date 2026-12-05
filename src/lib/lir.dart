/// The machine-level program representation, with its checker.
library;

export 'src/lir/block.dart';
export 'src/lir/fold.dart' show foldFunction;
export 'src/lir/instruction.dart';
export 'src/lir/isolate_data.dart';
export 'src/lir/evaluate.dart' show LirFault;
export 'src/lir/module.dart';
export 'src/lir/print.dart' show printModule, printFunction;
export 'src/lir/value.dart';
export 'src/lir/verify.dart' show LirError, verifyModule;
