// A record's fields come back in lanes of their own, each traced if it can hold
// an object.
final class Node(final int value, final Node? next);

int churn(int n) {
  var sum = 0;
  for (var i = 0; i < n; i++) {
    sum += Node(i, Node(i, null)).value;
  }
  return sum;
}

(Node, double, int?) made(int n) => n > 40
    ? made(n - 1)
    : (Node(n, Node(n + 1, null)), n / 2, n.isEven ? n : null);

(double, String, num) text(int n) {
  final r = made(n);
  churn(50);
  return (r.$2 * 2, 'n${r.$1.value}', r.$3 ?? 0.5);
}

({Object? any, Node node}) wide(int n) {
  final r = n > 50 ? wide(n - 1) : (node: Node(n, null), any: n / 4);
  churn(20);
  return (any: r.any, node: r.node);
}

(Node, Node) swap((Node, Node) pair, int n) {
  if (n == 0) return pair;
  final r = swap((pair.$2, pair.$1), n - 1);
  churn(9);
  return (r.$1, r.$2);
}

void main(List<String> args) {
  final n = args.length + 7;
  final kept = made(n), other = text(n + 1);
  churn(100);
  print(kept.$1.value + kept.$1.next!.value);
  print('${kept.$2} ${kept.$3} ${other.$1} ${other.$2} ${other.$3}');
  final s = swap((Node(1, null), Node(2, null)), n);
  churn(30);
  print('${s.$1.value} ${s.$2.value}');
  print(wide(n).any);
  print(wide(n).node.value);
  var pair = (Node(0, null), 0.5);
  for (var i = 0; i < n; i++) {
    pair = (Node(i, pair.$1), pair.$2 + i);
    churn(i);
  }
  print('${pair.$1.value} ${pair.$1.next!.value} ${pair.$2}');
}
