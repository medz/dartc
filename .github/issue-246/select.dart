import 'dart:ffi';

import 'package:dartc/interop.dart';

@Export<Int64 Function(Int64, Int64)>()
int combine(int x, int y) {
  final z = x + y;
  return z < 0 ? y : z;
}
