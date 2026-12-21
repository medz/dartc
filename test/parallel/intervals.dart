int intervals(int n) {
  var count = 0;
  for (var i = 0; i < n; i++) {
    final x = (i & 15) - 8;
    if (x.remainder(2.5) == 1.0) count++;
    if (x % 2.5 == 1.5) count++;
  }
  return count;
}

int independent(int n) => intervals(n) + intervals(n + 1);

int dependent(int n) => intervals(n + intervals(n));

void main(List<String> args) {
  final n = int.parse(args.first);
  if (args.length == 1) {
    print(independent(n));
  } else {
    print(dependent(n));
  }
}
