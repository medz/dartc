import 'dart:math' as math;

int min(int a, int b) => a + b;
String trace = '';

int read(String name, int value, {bool fails = false}) {
  trace += name;
  if (fails) throw StateError(name);
  return value;
}

void main() {
  const edge = 0x7fffffffffffffff;
  final values = [-edge - 1, -edge, -1, 0, 1, edge - 1, edge];
  var seed = 154239864;
  for (var i = 0; i < 12; i++) {
    seed ^= seed << 13;
    seed ^= seed >>> 7;
    seed ^= seed << 17;
    values.add(seed);
  }
  var pairs = 0;
  for (final a in values) {
    for (final b in values) {
      if (math.min(a, b) != (a <= b ? a : b) ||
          math.max<num>(a, b) != (a >= b ? a : b)) {
        throw StateError('extrema of $a and $b');
      }
      pairs++;
    }
  }
  print(pairs); // expect: 361
  print(math.max(read('a', 2), read('b', 3))); // expect: 3
  try {
    math.min(read('c', 4, fails: true), read('d', 5));
  } on StateError {
    print(trace);
  }
  // expect: abc
  final extracted = math.min<int>;
  print(extracted(7, 3)); // expect: 3
  print(min(7, 3)); // expect: 10
  print((1 / math.min(-0.0, 0.0)).isNegative); // expect: true
  print((1 / math.max(-0.0, 0.0)).isNegative); // expect: false
  print(math.max(1, double.nan).isNaN); // expect: true
}
