int fold(int end, int seed) {
  var x = seed;
  for (var i = 0; i < end; i++) {
    x = (x * 31 + i) & 0x7fffffff;
  }
  return x;
}

int pair(int n, int m) => fold(n, 37) + fold(m, 53);

int chained(int n, int m) => fold(n, fold(m, 53));

void main(List<String> args) {
  final n = int.parse(args.first);
  final m = int.parse(args.last);
  if (args.length == 2) {
    print(pair(n, m));
  } else {
    print(chained(n, m));
  }
}
