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

void main() {
  for (final n in [1, 2, 4]) {
    alias.sum = next = n * ++totals.count;
  }
  print('${totals.count} ${totals.sum} ${other.sum}');
  print(next = initial.sum);
  print('${totals.sum} ${initial.sum}');
}
