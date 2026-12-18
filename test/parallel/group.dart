int hash(int n, int h) => n < 1 ? h : hash(n - 1, h * 31 + n);

int combine(int n) =>
    hash(n, 37) +
    hash(n + 1, 37) +
    hash(n + 2, 37) +
    hash(n + 3, 37) +
    hash(n + 4, 37) +
    hash(n + 5, 37) +
    hash(n + 6, 37) +
    hash(n + 7, 37) +
    hash(n + 8, 37) +
    hash(n + 9, 37) +
    hash(n + 10, 37) +
    hash(n + 11, 37) +
    hash(n + 12, 37) +
    hash(n + 13, 37);

void main(List<String> args) {
  if (args.length == 1) {
    print(combine(int.parse(args.first)));
  } else {
    print(combine(30000000 + args.length));
  }
}
