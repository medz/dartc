// Suspended functions that call each other, and one that calls them.
Future<int> down(int n, int k, String s) async {
  if (n < 1) return k + s.length;
  await null;
  final v = await step(n, k, s);
  return v + 1;
}

Future<int> step(int n, int k, String s) => down(n - 1, k + n, s);

int other(int n, String s) {
  for (var i = 0; i < n; i++) {
    step(i, n, s).then(print);
  }
  return n;
}

Future<int> second(int n, String s) async {
  final a = await step(n, 2, s), b = await step(n, 3, s);
  return a * b;
}

Future<void> main() async {
  print(await down(3, 4, 'ab'));
  print(await second(3, 'abc'));
  print(other(3, 'x'));
  print(other(2, 'xy'));
}
