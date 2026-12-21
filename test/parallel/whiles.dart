// The same counted work as loops.dart, written as a while statement.
int fold(int end, int seed) {
  var x = seed, i = 0;
  while (i < end) {
    x = (x * 31 + i) & 0x7fffffff;
    i++;
  }
  return x;
}

// No bound on the number of iterations is known, so calls stay serial.
int steps(int n) {
  var count = 0;
  while (n > 1) {
    n = n % 2 == 0 ? n ~/ 2 : 3 * n + 1;
    count++;
  }
  return count;
}

int pair(int n, int m) => fold(n, 37) + fold(m, 53);

int unbounded(int n, int m) => steps(n) + steps(m);

void main(List<String> args) {
  final n = int.parse(args.first);
  final m = int.parse(args.last);
  if (args.length == 2) {
    print(pair(n, m));
  } else {
    print(unbounded(n, m));
  }
}
