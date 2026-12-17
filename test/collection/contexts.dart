final class Offset(final int base) {
  int apply(int n) => base + n;
}

int compare(int Function(int) f, int Function(int) g) {
  final n = Offset(3);
  return (f == g ? 100 : 0) + f(n.base) + g(n.base);
}

int choose(bool first, int Function(int) add) =>
    compare(add, first ? add : Offset(9).apply);

int share(int seed) => compare((n) => seed += n, (n) => seed + n);

void main() {
  print(choose(true, (n) => n + 1));
  print(choose(false, (n) => n + 1));
  print(share(5));
}
