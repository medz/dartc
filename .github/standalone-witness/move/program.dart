import 'dart:typed_data';

int mark(int index) =>
    (index & 4095) == 0 ? (19 + (index >> 12) * 73) & 255 : 0;

void main(List<String> args) {
  final n = int.parse(args[0]), times = int.parse(args[1]);
  final mode = int.parse(args[2]);
  if (n < 2 ||
      n > (1 << 26) ||
      times < 1 ||
      times > (1 << 25) ||
      mode < 0 ||
      mode > 2) {
    print(64);
    return;
  }
  final src = Uint8List(n + 1);
  final dst = mode == 0 ? Uint8List(n + 1) : src;
  final to = mode == 2 ? 0 : 1;
  final from = mode == 2 ? 1 : 0;
  for (var i = 0; i <= n; i += 4096) {
    src[i] = mark(i);
  }
  var total = 0;
  print(1);
  for (var i = 0; i < times; ++i) {
    if (mode == 0) src[n - 1] = i;
    dst.setRange(to, to + n, src, from);
    total += dst[mode == 2 ? 0 : n];
  }
  print(total);
  // Validate one byte per page after the hot interval. Every right shift
  // copies the original byte at max(0, i - times) to i. Left is symmetric.
  for (var i = 0; i < n; i += 4096) {
    final int at, expected;
    if (mode == 0) {
      at = i + 1;
      expected = i == n - 1 ? (times - 1) & 255 : mark(i);
    } else if (mode == 1) {
      at = i + times > n ? n : i + times;
      expected = mark(at < times ? 0 : at - times);
    } else {
      at = i < times ? 0 : i - times;
      expected = mark(at + times > n ? n : at + times);
    }
    if (dst[at] != expected) throw 'wrong byte';
  }
  if (mode == 0 && dst[0] != 0 ||
      mode == 1 && dst[0] != mark(0) ||
      mode == 2 && dst[n] != mark(n)) {
    throw 'wrong boundary';
  }
}
