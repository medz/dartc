import 'dart:ffi';

import 'package:dartc/interop.dart';

typedef Visit = Int32 Function(Int32);
typedef Callback = Pointer<NativeFunction<Visit>>;

final class Node(final int value, final Node? next);

@Export<Int64 Function(Int64)>()
int inner(int n) {
  Node? head;
  for (var i = 0; i < n; i++) {
    head = Node(i, head);
  }
  return sum(head, n);
}

int sum(Node? node, int n) {
  var result = 0;
  for (var i = 0; i < n; i++) {
    if (node != null) {
      result += node.value;
      node = node.next;
    }
  }
  return result;
}

@Export<Int64 Function(Callback, Int64)>()
int outer(Callback callback, int n) {
  final visit = callback.asFunction<int Function(int)>();
  Node? live;
  for (var i = 0; i < n; i++) {
    live = Node(i + 1, live);
  }
  final result = visit(n);
  return sum(live, n) + result;
}
