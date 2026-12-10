import 'dart:ffi';

import 'package:dartc/interop.dart';

/// Wraps at 64 bits, as Dart integers do.
@Export<Int64 Function(Int64, Int64)>()
int step(int x, int y) {
  final z = x + y;
  return z < 0 ? y : z;
}

@Export<Int32 Function(Int32, Int32)>(symbol: 'narrow_step')
int narrowStep(int x, int y) => x + y;
