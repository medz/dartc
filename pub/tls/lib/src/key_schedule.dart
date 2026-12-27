/// The keys of a connection, which follow from the secret that both sides share
/// and from what they said.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'aead.dart';
import 'cipher_suite.dart';
import 'hash.dart';
import 'hmac.dart';
import 'record.dart';

/// The secrets of TLS 1.3, each from the one before and something new.
/// [RFC 9846](https://www.rfc-editor.org/rfc/rfc9846#section-7.1)
final class KeySchedule(final Hash Function() _hash) {
  /// The secret of now, first that of a connection which nothing precedes.
  late var _secret = hkdfExtract(_hash, _zeros, _zeros);
  late final _zeros = Uint8List(_hash().digestBytes);

  /// Goes on to the secret that [shared] adds to, or nothing.
  void mix([Uint8List? shared]) {
    final salt = derive('derived', _hash().close());
    clear();
    _secret = hkdfExtract(_hash, salt, shared ?? _zeros);
    salt.fillRange(0, salt.length, 0);
  }

  /// A secret for the use [label] after messages with the digest [transcript].
  Uint8List derive(String label, Uint8List transcript) =>
      expandLabel(_hash, _secret, label, transcript, _zeros.length);

  /// Overwrites the secret.
  void clear() => _secret.fillRange(0, _secret.length, 0);
}

/// The first [length] bytes that follow from [secret] for the use [label] in
/// the place [context].
Uint8List expandLabel(
  Hash Function() hash,
  Uint8List secret,
  String label,
  Uint8List context,
  int length,
) {
  final name = utf8.encode('tls13 $label');
  final info = Uint8List(4 + name.length + context.length)
    ..[0] = length >> 8
    ..[1] = length & 255
    ..[2] = name.length
    ..setAll(3, name)
    ..[3 + name.length] = context.length
    ..setAll(4 + name.length, context);
  return hkdfExpand(hash, secret, info, length);
}

/// The protection of what the side with the [secret] of now sends.
Protection protectionOf(CipherSuite suite, Uint8List secret) {
  Uint8List bytes(String label, int length) =>
      expandLabel(suite.hash, secret, label, _nothing, length);
  final key = bytes('key', suite.cipher.keyBytes);
  final protection = Protection13(
    key,
    bytes('iv', Aead.nonceBytes),
    suite.cipher,
  );
  key.fillRange(0, key.length, 0);
  return protection;
}

/// The secret that comes after [secret], which this overwrites.
Uint8List nextSecret(Hash Function() hash, Uint8List secret) {
  final next = expandLabel(
    hash,
    secret,
    'traffic upd',
    _nothing,
    secret.length,
  );
  secret.fillRange(0, secret.length, 0);
  return next;
}

/// What the side with [secret] says at the end of its handshake, after messages
/// with the digest [transcript].
Uint8List finishedOf(
  Hash Function() hash,
  Uint8List secret,
  Uint8List transcript,
) {
  final key = expandLabel(hash, secret, 'finished', _nothing, secret.length);
  final hmac = Hmac(hash, key), code = hmac.of([transcript]);
  hmac.clear();
  key.fillRange(0, key.length, 0);
  return code;
}

final _nothing = Uint8List(0);

/// The first [length] bytes that follow in TLS 1.2 from [secret] for the use
/// [label] and [seed].
/// [RFC 5246](https://www.rfc-editor.org/rfc/rfc5246#section-5)
Uint8List expand12(
  Hash Function() hash,
  Uint8List secret,
  String label,
  Uint8List seed,
  int length,
) {
  final hmac = Hmac(hash, secret), result = Uint8List(length);
  final input = Uint8List(label.length + seed.length)
    ..setAll(0, utf8.encode(label))
    ..setAll(label.length, seed);
  var step = input;
  for (var at = 0; at < length;) {
    step = hmac.of([step]);
    final bytes = hmac.of([step, input]), rest = length - at;
    final count = rest < bytes.length ? rest : bytes.length;
    result.setRange(at, at + count, bytes);
    bytes.fillRange(0, bytes.length, 0);
    at += count;
  }
  hmac.clear();
  return result;
}

/// The protections of what the client and the server send in TLS 1.2, which
/// follow from the main [secret] and what both sides said at random.
(Protection, Protection) protections12(
  CipherSuite suite,
  Uint8List secret,
  Uint8List clientRandom,
  Uint8List serverRandom,
) {
  final cipher = suite.cipher, keyBytes = cipher.keyBytes;
  final startBytes = Protection12.startBytes(cipher);
  final keys = expand12(
    suite.hash,
    secret,
    'key expansion',
    Uint8List(64)
      ..setAll(0, serverRandom)
      ..setAll(32, clientRandom),
    2 * (keyBytes + startBytes),
  );
  Protection side(int index) {
    final start = 2 * keyBytes + index * startBytes;
    return Protection12(
      Uint8List.sublistView(keys, index * keyBytes, (index + 1) * keyBytes),
      Uint8List.sublistView(keys, start, start + startBytes),
      cipher,
    );
  }

  final both = (side(0), side(1));
  keys.fillRange(0, keys.length, 0);
  return both;
}
