import 'dart:ffi';

import 'package:dartc/interop.dart';

@Export<Int64 Function(Int64)>()
int identity(int value) => value;

@Export<Int64 Function(Int64, Int64)>()
int step(int x, int y) {
  final z = x + y;
  return z < 0 ? y : z;
}

@Export<Int64 Function(Int64, Int64)>()
int callStep(int x, int y) => step(identity(x), y);
