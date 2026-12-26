// Keeps a long chain of slots while refilling each with a fresh list, so old
// slots come to name young objects through the write barrier.
final class Node(final int value, final Node? next);

final class Slot(final Slot? next) {
  Node? item;
}

Slot slots(int n) => n == 0 ? Slot(null) : Slot(slots(n - 1));

Node? build(int n) => n == 0 ? null : Node(n, build(n - 1));

int sum(Node? list) => list == null ? 0 : list.value + sum(list.next);

int refill(Slot? slot, int n) {
  if (slot == null) return 0;
  slot.item = build(n);
  return refill(slot.next, n) + sum(slot.item);
}

int rounds(Slot first, int times, int n) =>
    times == 0 ? 0 : refill(first, n) + rounds(first, times - 1, n);

void main() {
  print(rounds(slots(1000), 300, 40));
}
