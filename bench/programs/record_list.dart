// Keeps records of three numbers in a list, reads them all and sorts them.
void main() {
  var seed = 12345, sum = 0;
  int next() => seed = (seed * 1103515245 + 12345) & 0x7fffffff;
  for (var round = 0; round < 10; round++) {
    final points = <(int, int, int)>[];
    for (var i = 0; i < 20000; i++) {
      points.add((next() & 1023, i, round));
    }
    for (final (x, y, z) in points) {
      sum += x ^ y + z;
    }
    for (var i = points.length - 1; i > 0; i -= 3) {
      final other = next() % i, point = points[i];
      points[i] = points[other];
      points[other] = point;
    }
    points.sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
    sum += points[points.length ~/ 2].$2;
  }
  print(sum);
}
