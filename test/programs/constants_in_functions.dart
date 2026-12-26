/// A constant in a function is the same object as an equal one elsewhere, and is
/// not computed where the function runs.
library;

import 'dart:async';

extension type const Name(String text) implements String {}

class Pair {
  final Object first;
  final num second;
  const Pair(this.first, [this.second = 1]);
}

T same<T>(T value) => value;
const int? none = 2 > 1 ? null : none;

void main() {
  const both = Name('a') + 'b', named = Name('ab');
  const sum = Name('a') + Name('b'), shifted = 1 << 3, text = 'x$shifted';
  print([
    for (final other in [both, named, sum]) identical('ab', other),
    identical(text, 'x8'),
    none,
  ]);
  const list = [1, 2],
      pairs = {
        'a': [Pair(1), (1, b: 2)],
      };
  const double half = 3;
  const int Function(int) function = same;
  const pair = Pair([], 2.5);
  print([
    identical(list, const [1, 2]),
    pairs['a']!.length,
    half,
    function(4),
    identical(pair, const Pair([], 2.5)),
  ]);
  FutureOr<Pair?> later = pair;
  print(later == const Pair([], 2.5));
}
