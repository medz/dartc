// Builds and sums short lists that die when the sum returns, so regions give
// them back without a collection.
final class Node(final int value, final Node? next);

Node? build(int n) => n == 0 ? null : Node(n, build(n - 1));

int sum(Node? list) => list == null ? 0 : list.value + sum(list.next);

int repeat(int times, int n) =>
    times == 0 ? 0 : sum(build(n)) + repeat(times - 1, n);

void main() {
  print(repeat(2000, 1000));
}
