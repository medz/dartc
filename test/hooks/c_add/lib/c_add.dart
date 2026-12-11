import 'dart:ffi';

/// Found in the library that the package's build hook compiles from C.
@Native<Int64 Function(Int64, Int64)>()
external int add(int x, int y);
