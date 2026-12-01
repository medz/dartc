// official: Dart 3.14.0 rounds the integer in mixed numeric comparisons, see dart-lang/sdk#64728.

class Comparison {
  final bool equal, unequal, less, atMost, greater, atLeast;

  const Comparison(num left, num right)
    : equal = left == right,
      unequal = left != right,
      less = left < right,
      atMost = left <= right,
      greater = left > right,
      atLeast = left >= right;

  (bool, bool, bool, bool, bool, bool) get result =>
      (equal, unequal, less, atMost, greater, atLeast);
}

void main() {
  const integer = 9007199254740993;
  const rounded = 9007199254740992.0;
  print(
    const Comparison(integer, rounded).result,
  ); // expect: (false, true, false, false, true, true)
  print(
    const Comparison(rounded, integer).result,
  ); // expect: (false, true, true, true, false, false)
  print(
    const Comparison(9007199254740992, rounded).result,
  ); // expect: (true, false, false, true, false, true)
  const roundedUp = 9007199254740995 < 9007199254740996.0;
  print(roundedUp); // expect: true
  const max = 9223372036854775807;
  const pastMax = 9223372036854775808.0;
  const min = -9223372036854775808;
  const minDouble = -9223372036854775808.0;
  const bounds = [max < pastMax, max == pastMax, minDouble < min + 1];
  print(bounds); // expect: [true, false, true]
}
