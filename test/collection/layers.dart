final class Fork(final Fork? a, final Fork? b, final Fork? c);

Fork grow(int height) => height == 0
    ? Fork(null, null, null)
    : Fork(grow(height - 1), grow(height - 1), grow(height - 1));

int weight(Fork tree) {
  final a = tree.a, b = tree.b, c = tree.c;
  return a == null || b == null || c == null
      ? 5
      : 11 + weight(c) + weight(a) + weight(b);
}

void main() {
  final retained = grow(4);
  for (var d = 0; d < 4; d++) {
    print(weight(grow(d)));
  }
  print(weight(retained));
}
