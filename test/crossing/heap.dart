// The caller owns the root. Only SSA allocates a Pair. Its first allocation
// must survive the second, and an old mutable root can acquire a young edge.
abstract class Item() {
  int read();
}

final class Leaf(final int value) extends Item {
  @override
  int read() => value;
}

final class Pair(final Item first, final Item second) extends Item {
  @override
  int read() => first.read() + second.read();
}

final class Root(Item first) {
  Item value = first;
}

Pair combine(Item item, int n) => Pair(Leaf(n), Pair(item, Leaf(n + 1)));

int update(Root root, Item item) {
  root.value = item;
  return 1;
}

Item first(Pair pair) => pair.first;

List<Item>? held;

void main(List<String> args) {
  final leaf = Leaf(args.length + 7);
  final root = Root(leaf);
  final hash = identityHashCode(leaf);
  var sum = 0;
  for (var i = 0; i < 4096; i++) {
    final pair = combine(leaf, i);
    sum += update(root, pair);
    if (i > 0 && held!.single.read() != 2 * i + 6) throw 'global';
    held = <Item>[pair];
    final saved = root.value as Pair;
    if (first(saved).read() != i ||
        saved.read() != i * 2 + 8 ||
        !identical((saved.second as Pair).first, leaf) ||
        identityHashCode(leaf) != hash) {
      throw i;
    }
    sum += saved.read();
  }
  print(sum);
}
