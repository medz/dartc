/// The types of C, and how its functions pass values.
library;

export 'package:dartc/compiler_api.dart'
    show Architecture, OperatingSystem, Target;

export 'src/native/call_block.dart';
export 'src/native/callbacks.dart';
export 'src/native/convention.dart' show ByAddress, InPieces, Passing, Piece;
export 'src/native/passing.dart';
export 'src/native/types.dart';
