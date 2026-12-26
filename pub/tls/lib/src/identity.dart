/// Who a side of a connection is.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'certificate.dart';
import 'failure.dart';
import 'hash.dart';
import 'pem.dart';
import 'public_key.dart';

/// A certificate, those that lead from it to somebody whom the other side
/// trusts, and the private key.
final class TlsIdentity._(
  /// The own certificate first.
  final List<Uint8List> certificates,
  final PrivateKey key,
) {
  /// The [certificates], the own one first, and its private [key], each as its
  /// bytes. The key may be in the format of PKCS #8, PKCS #1 or SEC 1.
  ///
  /// Throws a [TlsFailure] if one of them is damaged, or if the key is not that
  /// of the certificate or of a kind that is not known.
  factory der(Iterable<Uint8List> certificates, Uint8List key) {
    final chain = [...certificates], private = PrivateKey.of(key);
    if (chain.isEmpty) {
      throw const TlsFailure(.internalError, 'There is no certificate.');
    }
    final public = Certificate(chain.first).key, text = Uint8List(1);
    final algorithm = SignatureAlgorithm(
      private.curve == null ? .pss : .ecdsa,
      Sha256.new,
    );
    final signature = private.sign(algorithm, text, Random.secure());
    if (public == null || !public.verify(algorithm, text, signature)) {
      throw const TlsFailure(
        .internalError,
        'The private key is not that of the certificate.',
      );
    }
    return TlsIdentity._(chain, private);
  }

  /// As [TlsIdentity.der], for text in the format that begins with
  /// `-----BEGIN CERTIFICATE-----` and `-----BEGIN PRIVATE KEY-----`.
  factory pem(String certificates, String key) => .der(
    certificatesIn(utf8.encode(certificates)).map((one) => one.bytes),
    keyIn(utf8.encode(key)),
  );
}
