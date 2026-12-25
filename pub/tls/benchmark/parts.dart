import 'dart:typed_data';
import 'package:tls/src/aes_gcm_lanes.dart';

void main() {
  final c = AesGcmOfLanes(Uint8List(16)), n = Uint8List(12);
  final none = Uint8List(0), text = Uint8List(16384), small = Uint8List(64);
  final buffer = Uint8List(16384 + 64);
  void time(String name, void Function() run) {
    var best = 1 << 40;
    for (var i = 0; i < 40; i++) {
      final s = Stopwatch()..start();
      for (var j = 0; j < 500; j++) run();
      if (s.elapsedMicroseconds < best) best = s.elapsedMicroseconds;
    }
    print('$name ${16384 * 500 ~/ best} MB/s');
  }

  print(c.apply(n, n, buffer, 777, opens: false));
  buffer.fillRange(0, buffer.length, 0);
  time('all', () => c.apply(n, none, buffer, 16384, opens: false));
  time('hash and a copy', () => c.apply(n, text, small, 0, opens: false));
  time('copy', () => Uint8List(16384).setAll(0, text));
}
