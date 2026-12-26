import 'dart:typed_data';
import 'package:tls/src/aes_gcm.dart';

void main(List<String> a) {
  for (final bytes in [16, 32]) {
    final gcm = AesGcm(Uint8List(bytes)..[0] = 7);
    final nonce = Uint8List(12), more = Uint8List(5);
    final text = Uint8List(16384 + 64);
    for (var i = 0; i < text.length; i++) text[i] = i * 7;
    var best = 1 << 60, count = 60;
    Uint8List tag = nonce;
    for (var r = 0; r < 15; r++) {
      final w = Stopwatch()..start();
      for (var i = 0; i < count; i++) {
        tag = gcm.apply(nonce, more, text, 16384, opens: false);
      }
      final t = w.elapsedMicroseconds;
      if (t < best) best = t;
      
    }
    print('${bytes * 8}: ${(count * 16384 / best).round()} MB/s ${tag.map((x) => x.toRadixString(16)).join(' ')} ${text[77]}');
  }
}
