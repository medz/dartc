final class Number(final int value);

Number next(Number old, int delta) => Number(old.value + delta);

int sum(int n, int value) {
  if (n < 1) return value;
  return sum(n - 1, value + n);
}

// The two sums can run concurrently. The callback owns the object and
// the sum difference is n for every positive input.
int respond(int n) {
  final original = Number(n);
  final delta = sum(n, 0) - sum(n - 1, 0);
  return next(original, delta).value;
}
