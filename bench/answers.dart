import 'dart:convert';

import 'package:crypto/crypto.dart';

/// A literal answer, or the digest of a large, independently rendered
/// document. See README.md for the two pinned application inputs.
final class ExpectedOutput(final String value, {final bool digest = false}) {
  static String _hash(String text) =>
      sha256.convert(utf8.encode(text)).toString();

  String get hash => digest ? value : _hash(value);
  bool accepts(String actual) => (digest ? _hash(actual) : actual) == value;
}

/// All the programs in programs/ and the two external applications.
ExpectedOutput benchAnswer(String name, List<String> args) {
  int nodes(int depth) => (2 << depth) - 1;
  return switch (name) {
    'lists' => .new('${2000 * triangular(1000)}\n'),
    'kept' => .new('${300 * 1001 * triangular(40)}\n'),
    'record_sum' ||
    'sum' => .new('${_linear(int.parse(args.single), 4000000)}\n'),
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
