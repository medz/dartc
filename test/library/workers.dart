import 'dart:ffi';

import 'package:dartc/ffi.dart';

import 'dartc:memory';
import 'dartc:thread';

void _add(int at) {
  final sum = Pointer<Int64>.fromAddress(at), step = sum[1];
  for (var i = 0; i < 1000; i++) {
    sum.fetchAdd(step ~/ 1);
  }
}

/// What so many threads count together.
@Export<Int64 Function(Int64)>()
int counted(int threads) {
  final block = memory<Int64>(2);
  block.value = 0;
  block[1] = 2;
  final all = [
    for (var i = 0; i < threads; i++) Thread.start(_add, block.address),
  ];
  for (final thread in all) {
    thread.join();
  }
  final sum = block.value;
  memory.free(block);
  return sum;
}
