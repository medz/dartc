/// Prints how fast each algorithm is, in the best of some rounds.
///
///     dartc build benchmark/speed.dart -o speed && ./speed
///     dart compile exe benchmark/speed.dart -o speed && ./speed
///
/// Arguments select algorithms by the start of their names.
library;

import 'dart:typed_data';

import 'package:tls/src/aes_gcm.dart';
import 'package:tls/src/chacha20_poly1305.dart';
import 'package:tls/src/curve.dart';
import 'package:tls/src/hash.dart';
import 'package:tls/src/rsa.dart';
import 'package:tls/src/x25519.dart';

/// As much as a record of TLS holds.
final _record = Uint8List(16384),
    _nonce = Uint8List(12),
    _head = Uint8List(5),
    _key = Uint8List(32)..fillRange(0, 32, 0x5a);
final _chacha20 = ChaCha20Poly1305(_key);
final _aes128 = AesGcm(Uint8List(16)), _aes256 = AesGcm(_key);

/// What takes [_record] at once.
final _streams = <String, void Function()>{
  'SHA-256': () => (Sha256()..add(_record)).close(),
  'SHA-384': () => (Sha512.sha384()..add(_record)).close(),
  'ChaCha20-Poly1305': () => _chacha20.seal(_nonce, _head, _record),
  'AES-128-GCM': () => _aes128.seal(_nonce, _head, _record),
  'AES-256-GCM': () => _aes256.seal(_nonce, _head, _record),
};

final _digest = Sha256().close(), _long = Uint8List(48)..fillRange(0, 48, 0x5a);
final _point = Curve.p256.publicKey(_key)!;
final _point384 = Curve.p384.publicKey(_long)!;

final _signature = Uint8List(256)..fillRange(0, 256, 0x5a);
final _rsa = RsaKey.of(
  Uint8List(256)..fillRange(0, 256, 255),
  Uint8List.fromList([1, 0, 1]),
)!;

/// What a handshake does once or twice.
final _steps = <String, void Function()>{
  'X25519': () => x25519PublicKey(_key),
  'P-256': () => Curve.p256.publicKey(_key),
  // A wrong signature takes as long as a right one.
  'P-256 signature': () => Curve.p256.verify(_point, _digest, _key, _key),
  'P-384 signature': () => Curve.p384.verify(_point384, _digest, _long, _long),
  'RSA-2048 signature': () => _rsa.verify(_digest, _signature),
};

void main(List<String> arguments) {
  bool chosen(String name) =>
      arguments.isEmpty || arguments.any(name.startsWith);
  for (final MapEntry(key: name, value: run) in _streams.entries) {
    if (!chosen(name)) continue;
    final rate = _record.length / _microseconds(run);
    print('$name: ${rate.round()} MB/s');
  }
  for (final MapEntry(key: name, value: run) in _steps.entries) {
    if (chosen(name)) print('$name: ${_microseconds(run).round()} µs');
  }
}

/// How long [run] takes in the fastest of 20 rounds of 20 milliseconds.
double _microseconds(void Function() run) {
  var best = double.infinity;
  for (var round = 0; round < 20; round++) {
    final watch = Stopwatch()..start();
    var runs = 0;
    do {
      run();
      runs++;
    } while (watch.elapsedMilliseconds < 20);
    final each = watch.elapsedMicroseconds / runs;
    if (each < best) best = each;
  }
  return best;
}
