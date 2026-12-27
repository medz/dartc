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
final class const _Kind(
  final int number,
  final SignatureScheme scheme,
  final Hash Function() hash, [

  /// The bytes of a number of the curve.
  final int? curve,
]) {
  /// Whether a key of [curve], or of RSA if that is null, makes such signatures.
  bool fits(Curve? curve, {required bool isOld}) => isOld
      ? (this.curve == null) == (curve == null)
      : this.curve == curve?.bytes && scheme != .pkcs1;
}

/// All kinds, the best first. The ones of PKCS #1 are for
/// certificates and for TLS 1.2.
const _kinds = [
  _Kind(0x0403, .ecdsa, Sha256.new, 32),
  _Kind(0x0804, .pss, Sha256.new),
  _Kind(0x0401, .pkcs1, Sha256.new),
  _Kind(0x0503, .ecdsa, Sha512.sha384, 48),
  _Kind(0x0805, .pss, Sha512.sha384),
  _Kind(0x0501, .pkcs1, Sha512.sha384),
  _Kind(0x0806, .pss, Sha512.new),
  _Kind(0x0601, .pkcs1, Sha512.new),
];

/// The numbers of the kinds that are known.
List<int> get signatureKinds => [for (final kind in _kinds) kind.number];

/// The kind of signature by [key] that this side likes most of the [wanted]
/// ones, or null if none fits. In TLS 1.2, where [isOld], the kinds say less of
/// the key.
(int, SignatureAlgorithm)? kindFor(
  PrivateKey key,
  Uint8List wanted, {
  bool isOld = false,
}) {
  if (wanted.length.isOdd) throw malformedMessage;
  final numbers = [
    for (var i = 0; i < wanted.length; i += 2) wanted[i] << 8 | wanted[i + 1],
  ];
  for (final kind in _kinds) {
    if (numbers.contains(kind.number) && kind.fits(key.curve, isOld: isOld)) {
      return (kind.number, .new(kind.scheme, kind.hash));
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
  final number = fields.number(2), signature = fields.list(2);
  final kind = _kinds.where((kind) => kind.number == number).firstOrNull;
  fields.close();
  if (kind == null || !kind.fits(key.curve, isOld: isOld)) {
    throw const TlsFailure(
      .illegalParameter,
      'The other side signed in a way that does not fit its key.',
    );
  }
  final algorithm = SignatureAlgorithm(kind.scheme, kind.hash);
  if (!key.verify(algorithm, content, signature)) {
    throw const TlsFailure(
      .decryptError,
      'The other side does not have the key of its certificate.',
    );
  }
}
