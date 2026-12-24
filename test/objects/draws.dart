// [Random](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/math/random.dart) promises the range of each
// number and nothing about the sequence of a seed. A generator is a state that
// each draw changes, and dartc gives equal seeds equal sequences.
import 'dart:math';

/// Draws below bounds that depend on what was drawn, and counts those outside.
(int, int) walk(Random random, int steps) {
  var bound = 1, trail = 0, outside = 0;
  for (var i = 0; i < steps; i++) {
    final drawn = random.nextInt(bound);
    if (drawn < 0 || drawn >= bound) outside++;
    trail = (trail * 31 + drawn) & 0xffffffffffff;
    bound = 1 + (drawn * 7 + i) % 1000;
  }
  return (trail, outside);
}

String asks(Random random, int bound) {
  try {
    final drawn = random.nextInt(bound);
    return '${drawn >= 0 && drawn < bound}';
  } on RangeError catch (e) {
    return 'range ${e.invalidValue}';
  }
}

void main(List<String> args) {
  final seed = 42 + args.length;
  final one = Random(seed), two = Random(seed), other = Random(seed + 1);
  final first = walk(one, 5000), second = walk(one, 5000);
  print('${first.$2} ${second.$2} ${first == second}');
  print('${walk(two, 5000) == first} ${walk(two, 5000) == second}');
  print(walk(other, 5000) == first);
  // A draw from one generator leaves the other where it was.
  other.nextInt(9);
  print(one.nextInt(1 << 32) == two.nextInt(1 << 32));

  for (final bound in [1, 1 << 32, 0, -1, (1 << 32) + 1]) {
    print(asks(one, bound));
  }
  // A refused bound draws nothing.
  asks(two, 1);
  asks(two, 1 << 32);
  print(one.nextInt(1 << 32) == two.nextInt(1 << 32));

  final seen = List.filled(8, 0);
  var inside = true, trues = 0;
  for (var i = 0; i < 8000; i++) {
    seen[one.nextInt(8)]++;
    final part = one.nextDouble();
    if (part < 0 || part >= 1) inside = false;
    if (one.nextBool()) trues++;
  }
  // Each count has a mean of 1000 and 4000, with deviations of 30 and 45.
  print(seen.every((n) => n > 700 && n < 1300));
  print('$inside ${trues > 3550 && trues < 4450}');
}
