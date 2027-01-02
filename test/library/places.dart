import 'dart:ffi';

import 'package:dartc/ffi.dart';

import 'dartc:memory';

@Static(100)
external Pointer<Int32> get counts;

/// Adds what is at [i] in memory of each kind that a program has itself.
@Export<Int32 Function(Int32)>()
@heapless
int bump(int i) {
  final own = stack<Int32>(2);
  own[i % 2] = i;
  return counts[i] += text('abc').start[i % 3] + own[i % 2];
}
