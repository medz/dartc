import 'dart:typed_data';
import 'package:tls/src/aes_gcm.dart';
void main() {
  final a = AesGcm(Uint8List(16)), nonce = Uint8List(12), text = Uint8List(16384 + 64), none = Uint8List(64), big = Uint8List(16384);
  for (final (name, aside, n) in [('hash only', big, 0), ('both', Uint8List(0), 16384)]) {
    var best = 1 << 60;
    for (var j = 0; j < 9; j++) {
      final w = Stopwatch()..start();
      for (var i = 0; i < 1000; i++) a.apply(nonce, aside, n == 0 ? none : text, n, opens: false);
      if (w.elapsedMicroseconds < best) best = w.elapsedMicroseconds;
    }
    print('$name ${16384 * 1000 ~/ best} MB/s');
  }
}
