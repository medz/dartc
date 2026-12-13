final class Box(var int value);

int walk(int n, int acc) => n < 1 ? acc : walk(n - 1, 31 * acc + n);

int term(int n) => n < 5 ? 2 * n : n * n;

int sum(int n) => n < 1 ? 0 : term(n) + sum(n - 1);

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
  } else {
    // The short call still needs the original function.
    print(sum(n) + sum(4));
  }
}
