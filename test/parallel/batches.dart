int squares(int n, int acc) => n < 1 ? acc : squares(n - 1, acc + n * n);

// Each small sum starts with the preceding large sum's wrapped result.
int repeat(int times, int n) =>
    times == 0 ? 0 : squares(n * 2, squares(n * 8, 103)) + repeat(times - 1, n);

void main(List<String> args) {
  print(repeat(120, 250000 + args.length));
}
