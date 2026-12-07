import 'dart:ffi';

import 'package:dartc/interop.dart';

int _second(int x, int y) => y;

int _argument(int x, int y) => x < y ? _argument(y, x) : x;

int _choose(int x, int y) {
  final sum = x + y;
  return sum < 0 ? y : x;
}

@Export<Int64 Function(Int64, Int64)>()
int observe(int x, int y) {
  // The first argument still runs when the call to _second disappears.
  final a = _second(_argument(x, y), _second(y, x));
  if (x < 0) return _choose(_second(x, y), a);
  return _choose(_second(y, a), y);
}
