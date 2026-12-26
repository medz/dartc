// Only the fields of totals are ever seen. Another variable of the same
// class is read through an alias, and a third has a lazy initializer.
class Totals {
  int count = 0, sum = 0;
}

final totals = Totals();
final other = Totals();
final alias = other;
final initial = start();

Totals start() {
  print('start');
  return Totals()..sum = totals.sum;
}

set next(int n) => totals.sum += n;

int positive(int n) {
  if (n < 0) throw n;
  return n;
}

void record(int a, int b) {
  totals.count++;
  next = positive(a);
  next = positive(b);
}

void main() {
  for (final n in [-1, 0, 1, 4]) {
    try {
      record(n, n - 1);
    } on int catch (e) {
      print('caught $e at ${totals.count}');
    }
  }
  alias.sum = totals.count;
  print('${totals.sum} ${other.sum}');
  print(next = initial.sum);
  print('${totals.sum} ${initial.sum}');
}
