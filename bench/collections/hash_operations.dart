import 'dart:collection';

// Keep map and set runs in separate processes so one cannot populate the
// other's key hash caches. Construct all keys outside the timed regions.
void main(List<String> arguments) {
  final [collection, kind, size, repetitions] = arguments;
  final n = int.parse(size), passes = int.parse(repetitions);
  if (n < 2 || n > 1 << 20 || n & (n - 1) != 0 || passes < 1 || passes > 1024) {
    throw ArgumentError(
      'Use 2..2^20 keys (a power of two) and 1..1024 passes.',
    );
  }
  switch (kind) {
    case 'int':
      run(collection, n, passes, (i) => i);
    case 'text':
      run(collection, n, passes, (i) => 'key:$i');
    default:
      throw ArgumentError('Use int or text.');
  }
}

void run<K extends Object>(
  String collection,
  int n,
  int passes,
  K Function(int) key,
) {
  // An odd multiplier visits each slot once for a power-of-two size. Equal
  // text probes come from a separate interpolation, not from the inserted list.
  int slot(int i) => (i * 40503 + 17) & (n - 1);
  final keys = List.generate(n, key);
  final hits = List.generate(n, (i) => key(slot(i)));
  final misses = List.generate(n, (i) => key(n + slot(i)));
  final clock = Stopwatch();

  switch (collection) {
    case 'map':
      final map = <K, int>{};
      clock.start();
      for (var i = 0; i < n; i++) {
        map[keys[i]] = i + 1;
      }
      clock.stop();
      report(clock, 'insert', n, map.length, n);
      var sum = 0;
      clock.start();
      for (var pass = 0; pass < passes; pass++) {
        for (var i = 0; i < n; i++) {
          sum += map[hits[i]] ?? 0;
          sum += map[misses[i]] ?? 0;
        }
      }
      clock.stop();
      report(clock, 'lookup', 2 * n * passes, sum, n * (n + 1) ~/ 2 * passes);
      iterate(map.keys, keys, passes);
      // The timed aggregate alone would miss a permutation of the values.
      for (var i = 0; i < n; i++) {
        if (map[hits[i]] != slot(i) + 1 || map.containsKey(misses[i])) {
          throw StateError('Incorrect map value or membership at probe $i');
        }
      }
    case 'set':
      final set = HashSet<K>();
      clock.start();
      for (var i = 0; i < n; i++) {
        set.add(keys[i]);
      }
      clock.stop();
      report(clock, 'insert', n, set.length, n);
      var found = 0;
      clock.start();
      for (var pass = 0; pass < passes; pass++) {
        for (var i = 0; i < n; i++) {
          if (set.contains(hits[i])) found++;
          if (set.contains(misses[i])) found++;
        }
      }
      clock.stop();
      report(clock, 'lookup', 2 * n * passes, found, n * passes);
      iterate(set, keys, passes);
      for (var i = 0; i < n; i++) {
        if (!set.contains(hits[i]) || set.contains(misses[i])) {
          throw StateError('Incorrect set membership at probe $i');
        }
      }
    default:
      throw ArgumentError('Use map or set.');
  }
}

void report(
  Stopwatch clock,
  String phase,
  int operations,
  int checksum,
  int expected,
) {
  if (checksum != expected) {
    throw StateError('$phase: $checksum != $expected');
  }
  print('$phase ${clock.elapsedMicroseconds} $operations $checksum');
  clock.reset();
}

// Consume each element without hashing it or sorting the unordered set.
void iterate<K>(Iterable<K> elements, List<K> keys, int passes) {
  final n = keys.length, needle = keys[n ~/ 2];
  final clock = Stopwatch();
  var total = 0;
  clock.start();
  for (var pass = 0; pass < passes; pass++) {
    for (final element in elements) {
      total += identical(element, needle) ? 2 : 1;
    }
  }
  clock.stop();
  report(clock, 'iterate', n * passes, total, (n + 1) * passes);
}
