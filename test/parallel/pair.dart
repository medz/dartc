int squares(int n) => n < 1 ? 0 : n * n + squares(n - 1);

int pair(int n, int m) => squares(n) + squares(m + 1);

int repeat(int times, int n) =>
    times == 0 ? 0 : pair(n, n) + repeat(times - 1, n);

void main(List<String> args) {
  final count = args.length;
  if (count == 0) {
    print(pair(60000000, 60000000));
  } else if (count == 1) {
    print(pair(60000000, 100));
  } else if (count == 2) {
    print(pair(100, 100));
  } else {
    // Amortize process startup while paying for each creation and join.
    print(repeat(160, (count - 2) * 25000));
  }
}
