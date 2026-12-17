// The first object can leave on one edge. Only the second must survive
// building the chain on the other edge, including a refill and collection.
final class Link(final int value, final Link? next);

Link? chain(int n) => n == 0 ? null : Link(n, chain(n - 1));

Link select(int n) {
  final first = Link(41, null);
  final second = Link(73, null);
  if (n == 0) return first;
  final list = chain(n);
  if (list == null || list.value != n) return Link(-1, list);
  return second;
}

void main() {
  print(select(0).value);
  print(select(2800).value);
}
