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

final class _Cell(final int value, final _Cell? next);

/// Allocates and reads a list of [n] cells on the calling thread.
int chain(int n) {
  _Cell? head;
  for (var i = 1; i <= n; i++) {
    head = _Cell(i, head);
  }
  var sum = 0;
  var cell = head;
  for (var i = 0; i < n; i++) {
    if (cell != null) {
      sum += cell.value;
      cell = cell.next;
    }
  }
  return sum;
}

/// Independent scalar work can run on a worker. The heap stays with the
/// thread that entered from C.
@Export<Int64 Function(Int64, Int64)>()
int alongside(int n, int cells) {
  final a = walk(n, 0);
  final b = walk(n + 1, 1);
  return a + b + chain(cells);
}
