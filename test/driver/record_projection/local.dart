import 'dart:ffi';

import 'package:dartc/interop.dart';

@Export<Int64 Function(Int64, Int64)>()
int sum(int a, int b) {
  final pair = (a, b);
  return pair.$1 + pair.$2;
}
