import 'dart:ffi';

/// The process has this function too. The library of the package gives 100 more
/// for each call.
@Native<Int32 Function(Int32)>()
external int abs(int x);
