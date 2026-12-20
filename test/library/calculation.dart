import 'dart:math';

// The early return tests the incoming floating-point argument before
// the other path constructs a frame for pow.
double guarded(double x) {
  if (x == 2.0) return 9.0;
  return sqrt(pow(x, 2.0));
}

void main(List<String> args) {
  final n = args.length;
  final x = sqrt(n);
  print(pow(n, n - 2));
  print(pow(n, 3));
  print(pow(n, x));
  print(n.remainder(1.5));
  print((-x) % 1.25);
  print(-pow(x, 3));
  print(pow(x, 3) as double?);
  print(pow(x, 3).remainder(1.5));
  print(pow(x, 3) % 3);
  print(cos(sin(0)));
  print(guarded(x));
}
