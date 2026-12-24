// Counts records of three numbers in a map and looks for them in it.
void main() {
  var seed = 12345, sum = 0;
  int next() => seed = (seed * 1103515245 + 12345) & 0x7fffffff;
  for (var round = 0; round < 10; round++) {
    final counts = <(int, int, int), int>{};
    for (var i = 0; i < 20000; i++) {
      final point = (next() & 127, i & 63, round);
      counts[point] = (counts[point] ?? 0) + 1;
    }
    for (var x = 0; x < 128; x++) {
      for (var y = 0; y < 128; y++) {
        sum += counts[(x, y, round)] ?? 0;
      }
    }
    counts.forEach((point, count) => sum += (point.$1 ^ point.$2) * count);
  }
  print(sum);
}
