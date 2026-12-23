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

/// Loops may tell of an owner ahead only if there is one.
void relay(Root? root, Object other, List<Root> roots, int n) {
  final last = roots[n];
  for (var i = 0; i < n; i++) {
    final item = Pair(Leaf(i), Leaf(1));
    root?.value = item;
    if (other is Root) other.value = item;
    last.value = item;
  }
}

void spread(Root? root, Object other, Root from, int n) {
  for (var i = 0; i < n; i++) {
    final item = from.value;
    root?.value = item;
    if (other is Root) other.value = item;
  }
}

/// Collects several times and then fills what has become free.
void churn(Root root, Item item) {
  for (var i = 0; i < 64; i++) {
    if (List.filled(1 << 14, item).length < i) throw i;
  }
  for (var i = 0; i < 4096; i++) {
    update(root, combine(item, i));
  }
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
  churn(roots[2047], leaf);
  relay(null, sum, roots, 1024);
  relay(roots[0], roots[1], roots, 1025);
  roots[4].value = Leaf(1025);
  spread(null, leaf, roots[4], 3);
  spread(roots[2], roots[3], roots[4], 3);
  roots[4].value = leaf;
  churn(roots[2047], leaf);
  final kept = [
    for (final i in [0, 1, 1024, 1025, 2, 3]) roots[i].value.read(),
  ];
  if ('$kept' != '[1025, 1025, 1024, 1025, 1025, 1025]') throw kept;
  print(sum);
}
