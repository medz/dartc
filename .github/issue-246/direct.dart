import 'dart:ffi';

import 'package:dartc/interop.dart';

@Export<Int64 Function(Int64, Int64)>()
int combine(int x, int y) => x + y;
