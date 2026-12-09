import 'dart:ffi';

import 'package:dartc/interop.dart';

@Export<Int64 Function(Int64, Int64)>(symbol: 'sum')
int directSum(int a, int b) => a + b;
