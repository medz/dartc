import 'dart:ffi';

import 'package:dartc/interop.dart';

final class _Node(final int value, final _Node? next);

/// Straight-line code that returns, yet shares the heap with every other
/// call of it.
@Export<Int64 Function(Int64)>(symbol: 'pair_sum')
int pairSum(int x) {
  _Node? pair;
  pair = _Node(x + 1, pair);
  pair = _Node(x, pair);
  var sum = pair.value;
  final next = pair.next;
  if (next != null) {
    sum += next.value;
  }
  return sum;
}
