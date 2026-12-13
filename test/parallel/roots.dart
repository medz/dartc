import 'dart:ffi';
import 'dart:math';

import 'package:dartc/interop.dart';

int walk(int n, int acc) {
  if (n < 1) return acc;
  return walk(n - 1, acc * 31 + n);
}

double root(int n, double x) {
  final count = walk(n, 0);
  if (count == 0) return sqrt(count);
  return sqrt(x);
}

@Export<Double Function(Int64, Double)>()
double dependent(int n, double x) => root(n + 1, root(n, x));

@Export<Double Function(Int64, Double)>()
double independent(int n, double x) {
  final a = root(n, x);
  final b = root(n + 1, sqrt(n));
  if (n < 1) return b;
  return a;
}
