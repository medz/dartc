import 'dart:ffi';

import 'package:dartc/interop.dart';

int _sum(int x, int y) => x + y;

@Export<Int64 Function(Int64, Int64)>()
int sample(int x, int y) => _sum(x, y) - x;
