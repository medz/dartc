// What objects hold stays alive and apart, wherever the objects are.
class Node {
  final String name;
  Node? next;
  Node(this.name, [this.next]);
}

String text(int n) => 'n$n';

int length(Node? node) {
  var count = 0;
  for (; node != null; node = node.next) {
    count++;
  }
  return count;
}

/// Each new node goes into an object from before the loop.
int chain(int n) {
  final head = Node(text(0));
  for (var i = 1; i < n; i++) {
    head.next = Node(text(i), head.next);
  }
  return length(head);
}

String pair(int n) {
  final first = Node(text(n));
  final second = Node(text(n + 1), first);
  final read = second.next!;
  text(n + 2);
  return '${read.name} ${second.name}';
}

Node inner(Node outer) => outer.next!;

Node leaves(int n) {
  final kept = Node(text(n));
  final outer = Node(text(n + 1), kept);
  return inner(outer);
}

String swapped(int n) {
  var a = Node(text(1)), b = Node(text(2));
  for (var i = 0; i < n; i++) {
    final c = Node(text(i), a);
    a = b;
    b = c;
  }
  return '${a.name} ${b.name} ${length(b)}';
}

String deep(int n, String Function() above) {
  final name = text(n);
  String here() => '${above()} $name';
  return n == 0 ? here() : deep(n - 1, here);
}

String fails(int n) {
  final kept = Node(text(n));
  var seen = kept;
  try {
    seen = Node(text(n + 1), kept);
    if (n > 0) throw Node(text(n + 2), seen);
  } on Node catch (e) {
    return '${e.name} ${e.next!.name} ${e.next!.next!.name}';
  }
  return seen.name;
}

void main() {
  print(chain(5));
  print(pair(3));
  final kept = leaves(7), other = leaves(9);
  print('${kept.name} ${other.name}');
  print(swapped(4));
  print(deep(4, () => 'top'));
  print('${fails(0)} ${fails(1)}');
}
