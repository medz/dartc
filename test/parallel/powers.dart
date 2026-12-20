import 'dart:math';

double reciprocals(int n, double x) {
  for (var i = 0; i < n; i++) {
    x = pow(x, -1.0) as double;
  }
  return x;
}

double independent(int n) {
  final a = reciprocals(n, 2.0);
  final b = reciprocals(n + 1, 2.0);
  return pow(a, b) as double;
}

double dependent(int n) => reciprocals(n, reciprocals(n + 1, 2.0));

void main(List<String> args) {
  final n = int.parse(args.first);
  if (args.length == 1) {
    print(independent(n));
  } else {
    print(dependent(n));
  }
}
