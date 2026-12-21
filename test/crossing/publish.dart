final class Node(final int value, final Node? next);

final class Slot() {
  int writes = 0;
  Node? first;
}

Node? build(int n) => n == 0 ? null : Node(n, build(n - 1));

int sum(Node? head) => head == null ? 0 : head.value + sum(head.next);

Object? publish(Slot retained, Node? head, Object? proof) {
  // pub/ does not build `switch` yet, so this stays with the existing compiler.
  switch (retained.writes) {
    default:
      retained.writes++;
  }
  retained.first = head;
  return head == null ? null : proof;
}

Object? install(Slot retained, Object? proof, int n) {
  final head = build(n);
  return publish(retained, head, proof);
}

void main() {
  final slot = Slot();
  final token = Node(-1, null);
  var result = 0;
  for (var i = 0; i < 40000; i++) {
    if (!identical(install(slot, token, 1001), token)) throw i;
    result += sum(slot.first);
  }
  print(result + slot.writes);
}
