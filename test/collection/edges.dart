// Old roots take young pairs, whose first allocation must survive the second.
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

void main(List<String> args) {
  final leaf = Leaf(args.length + 7);
  final roots = <Root>[];
  for (var i = 0; i < 2048; i++) {
    roots.add(Root(leaf));
  }
  var sum = 0;
  for (var i = 0; i < 4096; i++) {
    final root = roots[i % 2048];
    sum += update(root, combine(leaf, i));
    final saved = root.value as Pair;
    if (saved.first.read() != i ||
        saved.read() != i * 2 + 8 ||
        !identical((saved.second as Pair).first, leaf)) {
      throw i;
    }
    sum += saved.read();
  }
  for (var i = 0; i < 2048; i++) {
    if (roots[i].value.read() != 2 * (2048 + i) + 8) throw 'edge $i';
  }
  print(sum);
}
