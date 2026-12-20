import 'dart:ffi';

import 'package:dartc/interop.dart';

@Export<Int64 Function(Int64, Int64)>()
int combine(int x, int y) {
  final pair = (x, y);
  return pair.$1 + pair.$2;
}
