/// The signatures by which a side shows that it has the key of its certificate.
library;

import 'dart:typed_data';

import 'curve.dart';
import 'failure.dart';
import 'hash.dart';
import 'message.dart';
import 'public_key.dart';

/// A kind of signature, by its number.
/// [RFC 9846](https://www.rfc-editor.org/rfc/rfc9846#section-4.3.3)
final class _Kind(
  final SignatureScheme scheme,
  final Hash Function() hash, [
  final Curve? curve,
]) {
  /// Whether a key of [curve], or of RSA if that is null, makes such signatures.
  bool fits(Curve? curve, {required bool isOld}) => isOld
      ? (this.curve == null) == (curve == null)
      : this.curve == curve && scheme != .pkcs1;
}

/// All kinds, those first that a client likes most. The ones of PKCS #1 are for
/// certificates and for TLS 1.2.
final _kinds = {
  0x0403: _Kind(.ecdsa, Sha256.new, .p256),
  0x0804: _Kind(.pss, Sha256.new),
  0x0401: _Kind(.pkcs1, Sha256.new),
  0x0503: _Kind(.ecdsa, Sha512.sha384, .p384),
  0x0805: _Kind(.pss, Sha512.sha384),
  0x0501: _Kind(.pkcs1, Sha512.sha384),
  0x0806: _Kind(.pss, Sha512.new),
  0x0601: _Kind(.pkcs1, Sha512.new),
};

/// The numbers of the kinds that a client knows.
Iterable<int> get signatureKinds => _kinds.keys;

/// The kind of signature by [key] that this side likes most of the [wanted]
/// ones, or null if none fits. In TLS 1.2, where [isOld], the kinds say less of
/// the key.
(int, SignatureAlgorithm)? kindFor(
  PrivateKey key,
  Uint8List wanted, {
  bool isOld = false,
}) {
  if (wanted.length.isOdd) throw malformedMessage;
  final numbers = {
    for (var i = 0; i < wanted.length; i += 2) wanted[i] << 8 | wanted[i + 1],
  };
  for (final MapEntry(key: number, value: kind) in _kinds.entries) {
    if (numbers.contains(number) && kind.fits(key.curve, isOld: isOld)) {
      return (number, .new(kind.scheme, kind.hash));
    }
  }
  return null;
}

/// Checks the signature that is the rest of [fields], made with [key] for
/// [content]. In TLS 1.2, where [isOld], the kinds say less of the key.
void checkSignature(
  FieldReader fields,
  PublicKey key,
  Uint8List content, {
  bool isOld = false,
}) {
  final kind = _kinds[fields.number(2)], signature = fields.list(2);
  fields.close();
  if (kind == null || !kind.fits(key.curve, isOld: isOld)) {
    throw const TlsFailure(
      .illegalParameter,
      'The server signed in a way that does not fit its key.',
    );
  }
  final algorithm = SignatureAlgorithm(kind.scheme, kind.hash);
  if (!key.verify(algorithm, content, signature)) {
    throw const TlsFailure(
      .decryptError,
      'The server does not have the key of its certificate.',
    );
  }
}
