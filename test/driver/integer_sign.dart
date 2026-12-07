import 'dart:ffi';

import 'package:dartc/interop.dart';

int _increment(int x, int y) {
  final next = x + 1;
  return next < 0 ? y : next;
}

// The tail call passes the arguments in the opposite registers.
int _nextOr(int fallback, int value) => _increment(value, fallback);

@Export<Int64 Function(Int64, Int64)>()
int signChecks(int x, int y) {
  final sum = x + y;
  final next = _nextOr(y, x);
  final afterCall = sum < 0 ? 1 : 0;
  final nonzero = (x + y) < 1 ? 2 : 0;
  final reversed = 0 < (x + y) ? 4 : 0;
  return afterCall + nonzero + reversed + (next < 0 ? 8 : 0);
}
