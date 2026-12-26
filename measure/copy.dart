import 'dart:typed_data';

// Nanoseconds for a copy or a fill of so many bytes, the least of many.
void main() {
  var sink = 0;
  for (final n in [8, 16, 24, 32, 48, 64, 128, 256, 512, 1024, 4096, 16384, 65536, 1 << 20]) {
    final from = Uint8List(n + 64), to = Uint8List(n + 64);
    void time(String name, void Function() run) {
      final rounds = (1 << 22) ~/ (n + 256) + 1, watch = Stopwatch();
      var best = 1 << 60;
      for (var sample = 0; sample < 15; sample++) {
        watch..reset()..start();
        for (var i = 0; i < rounds; i++) run();
        if (watch.elapsedMicroseconds < best) best = watch.elapsedMicroseconds;
      }
      print('$n $name ${(best * 1000 / rounds).toStringAsFixed(2)}');
    }

    time('same alignment', () => to.setRange(0, n, from));
    time('source off by 1', () => to.setRange(0, n, from, 1));
    time('target off by 1', () => to.setRange(1, n + 1, from));
    time('target off by 8', () => to.setRange(8, n + 8, from));
    time('zeros', () => to.fillRange(3, n, 0));
    time('ones', () => to.fillRange(3, n, 255));
    time('new list', () => sink += Uint8List(n).length);
  }
  if (sink == 1) print(sink);
}
