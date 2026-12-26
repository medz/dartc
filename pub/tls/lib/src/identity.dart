/// Who a side of a connection is.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'certificate.dart';
import 'der.dart';
import 'failure.dart';
import 'hash.dart';
import 'pem.dart';
import 'pkcs12.dart';
import 'public_key.dart';

/// A certificate, those that lead from it to somebody whom the other side
/// trusts, and the private key.
final class TlsIdentity._(
  /// The own certificate first.
  final List<Uint8List> certificates,
  final PrivateKey key,
) {
  /// The [certificates] in any order, and the private [key] of the own one, each
  /// as its bytes. The key may be in the format of PKCS #8, PKCS #1 or SEC 1.
  ///
  /// Throws a [TlsFailure] if one of them is damaged, or if the key is not that
  /// of a certificate or of a kind that is not known.
  factory der(Iterable<Uint8List> certificates, Uint8List key) {
    final left = [for (final bytes in certificates) Certificate(bytes)];
    final private = PrivateKey.of(key), text = Uint8List(1);
    final algorithm = SignatureAlgorithm(
      private.curve == null ? .pss : .ecdsa,
      Sha256.new,
    );
    final signature = private.sign(algorithm, text, Random.secure());
    var next = left.indexWhere(
      (one) => one.key?.verify(algorithm, text, signature) ?? false,
    );
    if (next < 0) {
      throw const TlsFailure(
        .internalError,
        'The private key is not that of a certificate.',
      );
    }
    final chain = <Uint8List>[];
    while (next >= 0) {
      final last = left.removeAt(next);
      chain.add(last.bytes);
      // One with the same names may be of an older key, which signed it.
      next = left.indexWhere((one) => _maySign(one, last));
    }
    return TlsIdentity._(chain, private);
  }

  /// Whether [certificate] is signed by [signer], as far as can be told here.
  static bool _maySign(Certificate signer, Certificate certificate) {
    if (!isSame(signer.subject, certificate.issuer)) return false;
    final key = signer.key, algorithm = certificate.algorithm;
    if (key == null || algorithm == null) return true;
    return key.verify(algorithm, certificate.signed, certificate.signature);
  }

  /// As [TlsIdentity.der], for text in the format that begins with
  /// `-----BEGIN CERTIFICATE-----` and `-----BEGIN PRIVATE KEY-----`. The
  /// [password] is that of the key, if it has one.
  factory pem(String certificates, String key, {String? password}) => .der(
    certificatesIn(utf8.encode(certificates)).map((one) => one.bytes),
    keyIn(utf8.encode(key), password),
  );

  /// What a [file] of PKCS #12 holds, which often has a name that ends with
  /// `.p12` or `.pfx`. Its certificates may be in any order.
  factory pkcs12(Uint8List file, {String password = ''}) {
    final bundle = Pkcs12.read(file, password), key = bundle.key;
    if (key == null) {
      throw const TlsFailure(.internalError, 'There is no private key.');
    }
    return TlsIdentity.der(bundle.certificates, key);
  }
}
