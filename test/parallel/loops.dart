int fold(int end, int seed) {
  var x = seed;
  for (var i = 0; i < end; i++) {
    x = (x * 31 + i) & 0x7fffffff;
  }
  return x;
}

int pair(int n, int m) => fold(n, 37) + fold(m, 53);

int chained(int n, int m) => fold(n, fold(m, 53));

/// Two functions that end in a call of each other and leave no frame behind.
int ping(int left, int n, int sum) =>
    left == 0 ? sum : pong(left - 1, sum + fold(n, 37) + fold(n + 1, 53));

int pong(int left, int sum) => left == 0 ? sum : ping(left - 1, 0, sum);

void main(List<String> args) {
  final n = int.parse(args.first);
  final m = int.parse(args.last);
  if (args[1] == 'tails') {
    print(ping(2 * m, n, 0));
  } else if (args.length == 2) {
    print(pair(n, m));
  } else {
    print(chained(n, m));
  }
}
