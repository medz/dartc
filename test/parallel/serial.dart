int count(int n, int acc) {
  if (n == 0) return acc;
  // Reading the carried value in the test prevents a reduction.
  return count(n - 1, acc < 0 ? 0 : acc + 1);
}

// The increment changes on every step and cannot be captured by a slice.
int growing(int n, int acc, int delta) =>
    n < 1 ? acc : growing(n - 1, acc + delta, delta + 1);

int log = 0;

int argument(int digit) {
  log = log * 10 + digit;
  return 1000000;
}

int effect(int n) {
  final result = count(n, 0);
  log = log + result;
  return result;
}

final class Box(final int value);

Box box(int n) => Box(n);

int read(int n) => box(count(n, 1)).value;

int inspect(Box object) => object.value;

// The address crosses a call. In products.dart the only use is a field read.
int throughCall(int n) => inspect(box(count(n, 1)));

int apply(int Function(int) op, int n) => op(n);

int squares(int n) => n < 1 ? 0 : n * n + squares(n - 1);

void main(List<String> args) {
  final n = 1000000 + args.length;
  final first = count(n, 0);
  print(count(first + 2, 1));
  print(count(argument(1), 0) + count(argument(2), 0));
  print(log);
  print(effect(n) + effect(n));
  print(log);
  print(throughCall(n) + throughCall(n));
  print(count(1, 0) + count(2, 0));
  print(apply(effect, n) + apply(effect, n));
  print(log);
  // One full grain still has no work for a helper.
  print(squares(250000));
  print(growing(n, 0, 1));
}
