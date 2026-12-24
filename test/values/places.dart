// Values keep their bits wherever arithmetic finds and leaves them: an int that
// may lose its sign where a general value holds it, bits at an index, shifts
// by a count that others outlive, and doubles read from fields.
import 'dart:typed_data';

final class Point(var double x, var double y, var int n);

Object? general(int n) => n;

String kinds(List<Object?> all) => [
  for (final v in all)
    v is int
        ? 'int'
        : v is bool
        ? 'bool'
        : v == null
        ? 'null'
        : '${v.runtimeType}',
].join(' ');

bool isSet(Uint8List bits, int i) => bits[i >> 3] >> (i & 7) & 1 != 0;
bool isClear(int word, int i) => (word >> (i & 63)) & 1 == 0;

int turned(int x, int n, int a, int b) =>
    ((x << (n & 31)) ^ a) + ((x >>> (n & 7)) ^ b) + (a >> (b & 63)) + n;

@pragma('vm:never-inline')
void step(Point p, Point q, double scale) {
  final dx = p.x - q.x, dy = q.y - p.y;
  final size = scale / (dx * dx + dy * dy);
  p.x -= dx * size;
  p.y = p.y / size - dy;
  q.x = size - q.x;
  q.n = p.n - q.n;
  p.n = 7 - (p.n & q.n);
}

void main(List<String> arguments) {
  final n = arguments.length;
  for (final i in [
    (1 << 62) - 1,
    1 << 62,
    -(1 << 62),
    -(1 << 62) - 1,
    0x7fffffffffffffff,
    1 << 63,
    0,
    -1,
  ]) {
    final value = general(i + n);
    print('$value ${value == i + n} ${[value].contains(i + n)}');
  }
  print(kinds([n, true, null, 'text', n == 0, 1 << 62, 2.5]));

  final bits = Uint8List.fromList([0x81, n + 0x42, 0xff]);
  print([for (var i = 0; i < 24; i++) isSet(bits, i) ? 1 : 0].join());
  final word = (1 << 63) + 5 + n;
  print([for (var i = 60; i < 68; i++) isClear(word, i)]);
  print([for (var i = 0; i < 4; i++) turned(i * 77 - 9, i + n, i - 2, 3 * i)]);

  final p = Point(1.5 + n, -2.25, 40), q = Point(0.5, 8, 9);
  for (var i = 0; i < 3; i++) {
    step(p, q, 0.75);
    print('${p.x} ${p.y} ${p.n} ${q.x} ${q.y} ${q.n}');
  }
}
