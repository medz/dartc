import 'dart:ffi';

import 'package:dartc/interop.dart';

@Export<
  Int64 Function(Int32, Int64, Int32, Int64, Int32, Int64, Int32, Int64)
>()
int signedWords(int a, int b, int c, int d, int e, int f, int g, int h) =>
    a - b + c - d + e - f + g - h;

@Export<Int64 Function(Int64)>()
int waitForNonnegative(int value) {
  if (value < 0) return waitForNonnegative(value);
  return value;
}
