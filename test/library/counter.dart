import 'dart:ffi';
import 'dart:isolate';

import 'package:dartc/ffi.dart';

int _count = 0;

/// The only variable is the state of each isolate, without a heap.
@Export<Int64 Function(Int64)>(symbol: 'count_on')
int countOn(int by) => _count += by;

@Export<Void Function()>(symbol: 'end_counting')
void endCounting() => Isolate.exit();
