// Keeps records of three numbers in a set and looks for them in it.
void main() {
  var seed = 12345, sum = 0;
  int next() => seed = (seed * 1103515245 + 12345) & 0x7fffffff;
  for (var round = 0; round < 10; round++) {
    final points = <(int, int, int)>{};
    for (var i = 0; i < 20000; i++) {
      points.add((next() & 127, i & 63, round));
    }
    for (var x = 0; x < 128; x++) {
      for (var y = 0; y < 128; y++) {
        if (points.contains((x, y, round))) sum += x * y;
      }
    }
    for (final (x, y, z) in points) {
      sum += x ^ y + z;
    }
  }
  print(sum);
}
