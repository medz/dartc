import 'dart:convert';

import 'package:dartc_digest/dartc_digest.dart';

/// A literal answer, or the digest of a large, independently rendered
/// document. See README.md for the two pinned application inputs.
final class ExpectedOutput(final String value, {final bool digest = false}) {
  static String _hash(String text) => hexOf(sha256(utf8.encode(text)));

  bool accepts(String actual) => (digest ? _hash(actual) : actual) == value;
}

/// All the programs in programs/ and the two external applications.
ExpectedOutput benchAnswer(String name, List<String> args) {
  int nodes(int depth) => (2 << depth) - 1;
  return switch (name) {
    'class_types' => .new('${_held()}\n'),
    'lists' => .new('${2000 * triangular(1000)}\n'),
    'kept' => .new('${300 * 1001 * triangular(40)}\n'),
    'pointers' => .new('${4000 * _addresses(1000)}\n'),
    'record_sum' ||
    'sum' => .new('${_linear(int.parse(args.single), 4000000)}\n'),
    'record_list' => .new('${_medians()}\n'),
    'record_map' => .new('${_points((x, y, _) => x ^ y) + 10 * 20000}\n'),
    'record_set' => .new(
      '${_points((x, y, z) => x * y + (x ^ y + z), once: true)}\n',
    ),
    'sieve' => .new('${_primeCount(4000000)}\n' * 8),
    'trees' => .new(
      [
        for (var d = 4; d <= 16; d += 4) '$d ${nodes(d) << (20 - d)}',
        '${nodes(16)}',
        '',
      ].join('\n'),
    ),
    'dart_style' => .new(
      '0ec61f26b6236878e8ececa35268d3d94cce96d2cb3bfcd2f38ac71fce2c0c07',
      digest: true,
    ),
    'markdown' => .new(
      '6e906657b228153296009c865a196c319803c1c51cc27b4360d9080f6eb76ad7',
      digest: true,
    ),
    _ => throw ArgumentError.value(name, 'unknown benchmark'),
  };
}

/// The sum of [count] addresses from 4104 on, 8 apart.
int _addresses(int count) => 4104 * count + 8 * triangular(count - 1);

/// The next number that the programs with random numbers draw after [seed].
int _drawn(int seed) => (seed * 1103515245 + 12345) & 0x7fffffff;

/// What `class_types` counts: of its 24 boxes the first half has a type argument
/// that numbers are of, except each third one from the second on, which holds
/// lists. The fourth box adds its weight, too.
int _held() {
  var seed = 12345, sum = 0;
  for (var i = 0; i < 1000000; i++) {
    seed = _drawn(seed);
    final box = (seed >> 8) % 24;
    if (box < 12 && box % 3 != 1) sum += box == 3 ? 5 : 1;
  }
  return sum;
}

/// What [value] gives for the points that the programs draw in each round, or
/// for each point of a round [once].
int _points(int Function(int x, int y, int z) value, {bool once = false}) {
  var seed = 12345, sum = 0;
  for (var z = 0; z < 10; z++) {
    final drawn = <int>{};
    for (var i = 0; i < 20000; i++) {
      seed = _drawn(seed);
      final x = seed & 127, y = i & 63;
      if (drawn.add(x << 6 | y) || !once) sum += value(x, y, z);
    }
  }
  return sum;
}

/// The sum over the points of `record_list`, which are numbers here, and the
/// second number of the point in the middle of each round.
int _medians() {
  const n = 20000;
  var seed = 12345, sum = 0;
  for (var z = 0; z < 10; z++) {
    final points = <int>[];
    for (var i = 0; i < n; i++) {
      seed = _drawn(seed);
      points.add((seed & 1023) * n + i);
      sum += (seed & 1023) ^ i + z;
    }
    // The program draws again to mix the points.
    for (var i = n - 1; i > 0; i -= 3) {
      seed = _drawn(seed);
    }
    sum += (points..sort())[n ~/ 2] % n;
  }
  return sum;
}

int triangular(int n) => n * (n + 1) ~/ 2;

/// A block of k iterations maps (v,i) to (a*v + b*i + c, i+k).
/// Square the transformation modulo 2^31, applying the selected powers.
int _linear(int seed, int n) {
  const mask = 0x7fffffff;
  var a = 31, b = 1, c = 0, k = 1, i = 0, v = seed;
  while (n != 0) {
    if (n.isOdd) {
      v = (a * v + b * i + c) & mask;
      i += k;
    }
    c = ((a + 1) * c + b * k) & mask;
    b = ((a + 1) * b) & mask;
    a = (a * a) & mask;
    k *= 2;
    n >>= 1;
  }
  return v;
}

/// Count by least prime factor using only the distinct quotients of n.
/// A factor p removes the products p*q with no factor of q below p.
int _primeCount(int n) {
  final counts = <int, int>{};
  for (var i = 1; i <= n;) {
    final q = n ~/ i;
    counts[q] = q - 1;
    i = n ~/ q + 1;
  }
  for (var p = 2; p * p <= n; p++) {
    final smaller = counts[p - 1]!;
    if (counts[p] == smaller) continue;
    for (final q in counts.keys) {
      if (q < p * p) break;
      counts[q] = counts[q]! - (counts[q ~/ p]! - smaller);
    }
  }
  return counts[n]!;
}
