import 'dart:ffi';

import 'package:dartc/interop.dart';

part 'pair.dart';

@Export<Int64 Function(Int64, Int64)>()
int first(int x, int y) => _pair(x, y).$1;

int _sum((int, int) pair) => pair.$1 + pair.$2;
int _difference((int, int) pair) => pair.$1 - pair.$2;
int _apply(int Function((int, int)) read, (int, int) pair) => read(pair);

@Export<Int64 Function(Int64, Int64)>()
int consume(int x, int y) {
  final pair = _pair(x, y);
  if (x < y) return _apply(_sum, pair);
  return _apply(_difference, pair);
}
