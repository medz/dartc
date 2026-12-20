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
  print(pow(pow(n, 3), 2));
  print(pow(n, x));
  print(n.remainder(1.5));
  print((-x) % 1.25);
  print(-pow(x, 3));
  print(pow(x, 3) as double?);
  print(pow(x, 3).remainder(1.5));
  print(pow(x, 3) % 3);
  print(cos(sin(0)));
  print(guarded(x));

  // A unit base wins even when the exponent is NaN.
  final level = sqrt(log(pow((n + 1) % 3.0, exp(sqrt(-1.0)))));
  print(level == level);
  // At x = 2, the quotient ties to -0. At x = 0 the angle is -pi/2.
  final angle = sqrt(tan(atan2(asin(-double.minPositive), x % 3.0)));
  print(angle == angle);
}
