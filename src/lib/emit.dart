/// Machine code generation from the machine-level representation.
library;

export 'src/emit/code.dart';
export 'src/emit/compact_gate.dart' show ColdEntries;
export 'src/emit/emit.dart' show emitCode, linuxEntrySymbol;
export 'src/emit/stack_maps.dart' show StackMap, ThrowTarget, encodeStackMaps;
export 'src/emit/unsupported.dart';
