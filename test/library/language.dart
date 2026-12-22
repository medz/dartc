import 'dart:ffi';

import 'package:dartc/interop.dart';

final _seen = <int>[];

@Export<Int64 Function(Int64)>()
int square(int n) {
  _seen.add(n);
  print('square $n of $_seen');
  return n * n;
}

@Export<Void Function(Int64)>()
void later(int n) {
  Future(() => print('later $n'));
}

@Export<Double Function(Double, Pointer<Int32>, Int32)>()
double mean(double base, Pointer<Int32> values, int count) =>
    base + values.asTypedList(count).fold<int>(0, (a, b) => a + b) / count;

@Export<Void Function(Int64)>()
void limit(int n) {
  if (n > 2) throw StateError('no $n');
  print('fine');
}
