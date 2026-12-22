class Node(final int value, final Node? next);

int churn(int n) {
  var sum = 0;
  for (var i = 0; i < n; i++) {
    sum += Node(i, Node(i, null)).value;
  }
  return sum;
}

// The node is passed on the stack and nothing else refers to it. The doubles
// change places on each call.
double mixed(
  int a,
  double b,
  int c,
  double d,
  int e,
  double f,
  int g,
  double h,
  int i,
  double j,
  int k,
  double l,
  int m,
  double n,
  int o,
  double p,
  int q,
  double r,
  Node node,
  double t,
) {
  if (a > 0) {
    final next = Node(node.value + 1, node);
    return mixed(
      a - 1,
      t,
      e,
      b,
      g,
      d,
      i,
      f,
      k,
      h,
      m,
      j,
      o,
      l,
      q,
      n,
      c,
      p,
      next,
      r,
    );
  }
  churn(9);
  print(c + 2 * e + 3 * g + 4 * i + 5 * k + 6 * m + 7 * o + 8 * q);
  print(node.value + (node.next?.value ?? 0));
  return t;
}

(int, int, int, int, int, int, int, int, int, int) lanes(int n) {
  if (n == 0) return (1, 2, 3, 4, 5, 6, 7, 8, 9, 10);
  return turned(n - 1);
}

(int, int, int, int, int, int, int, int, int, int) turned(int n) {
  final r = lanes(n);
  churn(n);
  return (r.$10, r.$1, r.$2, r.$3, r.$4, r.$5, r.$6, r.$7, r.$8, r.$9 + n);
}

void main(List<String> args) {
  final n = args.length + 2;
  final last = mixed(
    n,
    1,
    2,
    3,
    4,
    5,
    6,
    7,
    8,
    9,
    10,
    11,
    12,
    13,
    14,
    15,
    16,
    17,
    Node(20, null),
    19,
  );
  print(last);
  final r = lanes(n);
  print('${r.$1} ${r.$2} ${r.$3} ${r.$4} ${r.$5} ${r.$6} ${r.$7} ${r.$8}');
  print(r.$9 + r.$10);
}
