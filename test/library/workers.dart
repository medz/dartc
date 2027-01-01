import 'dart:ffi';

import 'package:dartc/ffi.dart';

import 'dartc:memory';
import 'dartc:thread';

void _add(int at) {
  final sum = Address(at), step = (sum + 8).int64;
  for (var i = 0; i < 1000; i++) {
    sum.fetchAddInt64(step ~/ 1);
  }
}

/// What so many threads count together.
@Export<Int64 Function(Int64)>()
int counted(int threads) {
  final block = Address.allocate(16);
  block.int64 = 0;
  (block + 8).int64 = 2;
  final all = [
    for (var i = 0; i < threads; i++) Thread.start(_add, block.value),
  ];
  for (final thread in all) {
    thread.join();
  }
  final sum = block.int64;
  block.free();
  return sum;
}
