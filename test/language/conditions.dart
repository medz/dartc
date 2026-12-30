// A condition that a variable keeps tells of assignments and types what it told where it was asked (#1034), and `identical` tells of null what `==` does (#1035).
import 'dart:core' as core;
import 'dart:core';

String? longest(List<String> words) {
  final String word;
  final isLong = words.isNotEmpty && (word = words.last).length > 3;
  return isLong ? word.toUpperCase() : null;
}

double shifted(double? base, double? Function() next) {
  final double? own;
  final bool isAligned = base != null && (own = next()) != null;
  if (isAligned) return base + own!;
  return -1;
}

int length(String? text) => identical(text, null) ? -1 : text.length;

int reversed(String? text) {
  final isSome = !core.identical((null), (text));
  if (isSome) return text.length;
  return -1;
}

void main() {
  print([
    longest([]),
    longest(['one']),
    longest(['one', 'three']),
  ]);
  print([shifted(null, () => 1), shifted(1, () => null), shifted(1, () => 2)]);
  print([length(null), length('four'), reversed(null), reversed('four')]);
}
