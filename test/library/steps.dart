import 'dart:ffi';

import 'package:dartc/interop.dart';

/// Wraps at 64 bits, as Dart integers do.
@Export<Int64 Function(Int64, Int64)>()
int step(int x, int y) {
  final z = x + y;
  return z < 0 ? y : z;
}

@Export<Int64 Function(Int64, Int64)>(symbol: 'call_step')
int callStep(int x, int y) => step(x, y);

@Export<Int64 Function(Int64, Int64)>(symbol: 'direct_sum')
int directSum(int x, int y) => x + y;

@Export<Int64 Function(Int64, Int64)>(symbol: 'record_sum')
int recordSum(int x, int y) {
  final pair = (x, y);
  return pair.$1 + pair.$2;
}

@Export<Int32 Function(Int32, Int32)>(symbol: 'narrow_step')
int narrowStep(int x, int y) => x + y;

final class _Node(final int value, final _Node? next);

/// Builds a list of [count] objects, newest first, and sums it.
@Export<Int64 Function(Int64)>(symbol: 'list_sum')
int listSum(int count) {
  _Node? head;
  for (var i = 1; i <= count; i++) {
    head = _Node(i, head);
  }
  var sum = 0;
  var node = head;
  for (var i = 0; i < count; i++) {
    if (node != null) {
      sum += node.value;
      node = node.next;
    }
  }
  return sum;
}

/// Dart calls [listSum] too, so C enters it through its own adapter.
@Export<Int64 Function(Int64)>(symbol: 'list_sums')
int listSums(int count) => listSum(count) + listSum(count + 1);
