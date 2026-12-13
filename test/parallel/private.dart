final class Box(var int value);

int walk(int n, int acc) => n < 1 ? acc : walk(n - 1, 31 * acc + n);

int wrapped(int n) => walk(n, walk(1000000, 1));

int term(int n) => n < 5 ? 2 * n : n * n;

int sum(int factor, int n) => n < 1 ? 0 : factor * term(n) + sum(factor, n - 1);

int seeded(int acc, int bias, int n, int factor) =>
    n < 1 ? acc : seeded(acc + (n * factor + bias), bias, n - 1, factor);

int local(int n, bool first) {
  final total = walk(n, 0);
  final box = Box(total);
  box.value = box.value + 1;
  final fields = (total, box.value);
  if (first) return fields.$1;
  return fields.$2;
}

void main(List<String> args) {
  final n = 1000000 + args.length;
  if (n == 1000000) {
    print(local(n, true) + local(n, false));
  } else if (n == 1000001) {
    // The short call still needs the original function.
    print(sum(3, n) + sum(3, 4));
  } else if (n == 1000002) {
    print(seeded(17, 7, n, 3));
  } else {
    print(wrapped(1) + wrapped(2));
  }
}
