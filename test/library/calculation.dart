import 'dart:math';

void main(List<String> args) {
  final n = args.length;
  final x = sqrt(n);
  print(pow(n, n - 2));
  print(pow(n, 3));
  print(pow(n, x));
  print(n.remainder(1.5));
  print((-x) % 1.25);
  print(cos(sin(0)));
}
